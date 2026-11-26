# StartTech application

This repository contains the StartTech MuchToDo application and its delivery pipelines. The React frontend is built into static files and published to a private S3 bucket behind CloudFront. The Go REST API is packaged as a container image, pushed to Amazon ECR and deployed to Amazon EKS. The AWS platform itself is defined in the companion repository `starttech-infra`.

## How the pieces fit together

1. A user opens `https://<distribution>.cloudfront.net`. CloudFront serves the React build from the S3 origin `S3-Frontend`.
2. The frontend calls the API with relative paths under `/api/v1`, for example `/api/v1/health`. CloudFront sends every `/api/*` request to the origin `ALB-Backend` without caching.
3. The ALB is created by the AWS Load Balancer Controller from `k8s/ingress.yaml`. It forwards `/api` traffic to the `backend-api` service and its pods on port 8080.
4. The API stores data in MongoDB Atlas through `MONGO_URI` and caches lookups in ElastiCache Redis through `REDIS_HOST`.
5. The API writes structured JSON logs to stdout, so Container Insights or Fluent Bit can collect them without extra parsing.

Because the browser only ever talks to the CloudFront HTTPS domain, there is no mixed content and no backend domain is hardcoded in the bundle.

## Repository layout

```text
starttech-application/
  .github/workflows/
    frontend-ci-cd.yml
    backend-ci-cd.yml
  frontend/            React, Vite and TypeScript source
    package.json
    src/
  backend/             Go source
    main.go
    Dockerfile
    internal/
  k8s/
    deployment.yaml
    service.yaml
    ingress.yaml
  scripts/
    deploy-frontend.sh
    deploy-backend.sh
    health-check.sh
    rollback.sh
  README.md
```

## Backend

The API is a Gin application in `backend`.

1. Every API route lives under `/api/v1`. The health check is `GET /api/v1/health`, and `GET /health` remains available at the root for tooling. The health response reports the database and cache status and returns 503 when MongoDB is unreachable.
2. Configuration comes from environment variables. `MONGO_URI` holds the Atlas connection string. `REDIS_HOST` holds the ElastiCache address, and `REDIS_PORT` defaults to 6379. When `REDIS_HOST` is set, caching is enabled automatically. Other settings are `PORT` (default 8080), `DB_NAME`, `JWT_SECRET_KEY`, `LOG_LEVEL`, `LOG_FORMAT` (default `json`), `ALLOWED_ORIGINS`, `COOKIE_DOMAINS` and `SECURE_COOKIE`.
3. Logging uses the Go `log/slog` JSON handler on stdout. Every request produces a start entry and a completion entry with a request id, method, path, status and latency.
4. If Redis is unreachable at startup the API logs a warning and continues without caching instead of exiting.
5. The Dockerfile uses a multi stage build. The Go binary is compiled statically and copied into a distroless image that runs as a non root user on port 8080.

Run the tests locally.

```bash
cd backend
go test ./...
```

## Frontend

The React application lives in `frontend`. The API client in `src/lib/apiClient.ts` uses the fixed base path `/api/v1`, so every request is relative to the page origin. During local development Vite proxies `/api` to `http://localhost:8080`.

```bash
cd frontend
npm ci
npm run dev
```

## Kubernetes manifests

1. `k8s/deployment.yaml` defines `deployment/backend-api` with two replicas and a `RollingUpdate` strategy of `maxSurge: 1` and `maxUnavailable: 0`, so capacity never drops during a release. The container listens on port 8080. Readiness uses `/api/v1/health` and liveness uses `/api/v1/ping`. The pod runs as a non root user with a read only root filesystem and all Linux capabilities dropped.
2. `k8s/service.yaml` exposes the pods as a `ClusterIP` service on port 80 with target port 8080.
3. `k8s/ingress.yaml` uses the `alb` ingress class. The ALB is internet facing, uses IP targets and runs its health check against `/api/v1/health`.
4. Runtime values come from the ConfigMap `backend-config` (`REDIS_HOST`, `REDIS_PORT`, `ALLOWED_ORIGINS`, `COOKIE_DOMAINS`) and the Secret `backend-secrets` (`MONGO_URI`, `JWT_SECRET_KEY`). The backend pipeline creates both from live AWS data and GitHub secrets, so no secret is stored in Git.

## Pipelines

### Frontend pipeline

`.github/workflows/frontend-ci-cd.yml` runs on changes to `frontend`.

1. Installs packages with `npm ci`.
2. Runs `npm audit`. The job fails on high or critical findings in production dependencies.
3. Lints and compiles the static site with `npm run build`.
4. Uploads the build to the S3 bucket with `aws s3 sync`. Hashed assets are cached for a year and `index.html` is never cached.
5. Invalidates CloudFront with `aws cloudfront create-invalidation --distribution-id <id> --paths "/*"`.

### Backend pipeline

`.github/workflows/backend-ci-cd.yml` runs on changes to `backend` or `k8s`.

1. Runs `go vet` and `go test ./...`.
2. Builds the Docker image and tags it with the git SHA.
3. Scans the image with Trivy and fails on fixable high or critical vulnerabilities. The Trivy action is pinned to the commit of release 0.35.0, the release that was not affected by the March 2026 trivy action compromise. ECR also scans every image on push.
4. Authenticates to Amazon ECR and pushes the tagged image.
5. Rewrites the image line in `k8s/deployment.yaml` with the new tag.
6. Runs `aws eks update-kubeconfig`, refreshes the ConfigMap and Secret, and runs `kubectl apply -f k8s/`.
7. Verifies the release with `kubectl rollout status deployment/backend-api`. If the rollout fails, the workflow runs `kubectl rollout undo` automatically.
8. Points the CloudFront `ALB-Backend` origin at the ingress ALB when it has changed, then calls the health endpoint through CloudFront.

Pull requests run the tests, the image build and the scan, but never deploy.

### Required GitHub configuration

Add these repository secrets under Settings, Secrets and variables, Actions.

1. `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` for an IAM principal that can push to ECR, access the EKS cluster, write to the bucket and update CloudFront. It must be the principal that created the cluster or one listed in `admin_principal_arns` in the infrastructure repository.
2. `MONGO_URI`, the MongoDB Atlas connection string.
3. `JWT_SECRET_KEY`, optional. When it is absent the first deployment generates a random key and later deployments reuse it.

The bucket and distribution are discovered automatically by name. To pin them, add the repository variables `S3_BUCKET` and `CLOUDFRONT_DISTRIBUTION_ID`.

## Scripts

1. `scripts/deploy-frontend.sh` installs, audits, builds and publishes the frontend, then invalidates CloudFront.
2. `scripts/deploy-backend.sh` builds and pushes the image, updates the manifest, applies the ConfigMap, Secret and manifests, waits for the rollout and rolls back on failure. `scripts/deploy-backend.sh sync-origin` only updates the CloudFront ALB origin.
3. `scripts/health-check.sh` checks the API health endpoint, the site root and a client side route through CloudFront. Set `ONLY_API=1` to check only the API.
4. `scripts/rollback.sh backend [revision]` undoes the last backend rollout or returns to a given revision. `scripts/rollback.sh frontend <git ref>` rebuilds and republishes the frontend from an earlier commit. `scripts/rollback.sh history` lists rollout revisions.

## First deployment order

1. Apply the infrastructure from `starttech-infra`.
2. Allow the NAT Gateway address from the infrastructure outputs in the MongoDB Atlas network access list.
3. Add the secrets listed above to this repository.
4. Run the backend pipeline. It creates the ALB through the ingress and connects it to CloudFront.
5. Run the frontend pipeline.
6. Run `scripts/health-check.sh` to confirm that the API and the site respond through CloudFront.

## Notes

1. CloudFront applies the 403 and 404 rewrite to every origin, as the assessment requires. An API route that returns 404 through CloudFront therefore receives the application shell instead. Valid API calls are not affected.
2. The upstream integration tests in `backend/internal/handlers` are behind the `integration` build tag and need Docker. Run them with `INTEGRATION=1 go test -tags integration ./...`.
