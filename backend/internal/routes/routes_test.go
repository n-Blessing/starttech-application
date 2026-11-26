package routes

import (
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
	"go.mongodb.org/mongo-driver/mongo"
	"go.mongodb.org/mongo-driver/mongo/options"

	"github.com/n-Blessing/starttech-application/backend/internal/cache"
	"github.com/n-Blessing/starttech-application/backend/internal/handlers"
)

// TestHealthRoutesAreRegistered verifies that the health endpoint is reachable
// under the /api/v1 prefix used by CloudFront and at the root path. No database
// is running, so the handler is expected to answer 503 rather than 404.
func TestHealthRoutesAreRegistered(t *testing.T) {
	gin.SetMode(gin.TestMode)

	client, err := mongo.NewClient(options.Client().ApplyURI("mongodb://127.0.0.1:1"))
	if err != nil {
		t.Fatalf("could not create mongo client: %v", err)
	}

	router := gin.New()
	health := handlers.NewHealthHandler(client, &cache.NoOpCache{}, false)
	noop := func(c *gin.Context) { c.Next() }
	RegisterRoutes(router, &handlers.UserHandler{}, &handlers.TodoHandler{}, health, noop)

	for _, path := range []string{APIPrefix + "/health", "/health"} {
		rec := httptest.NewRecorder()
		req := httptest.NewRequest(http.MethodGet, path, nil)
		router.ServeHTTP(rec, req)

		if rec.Code == http.StatusNotFound {
			t.Errorf("%s returned 404, expected the health handler to respond", path)
		}
		if ct := rec.Header().Get("Content-Type"); ct == "" {
			t.Errorf("%s returned no content type", path)
		}
	}
}
