import axios from 'axios';

// The frontend and the API are served from the same CloudFront distribution.
// CloudFront routes every request that matches /api/* to the backend ALB, so the
// client always uses a relative base path. This avoids mixed content errors and
// removes any hardcoded backend domain from the bundle.
const API_BASE_URL = '/api/v1';

export const apiClient = axios.create({
    baseURL: API_BASE_URL,
    withCredentials: true, // Crucial for httpOnly cookies
});
