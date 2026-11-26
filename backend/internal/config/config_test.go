package config

import (
	"testing"

	"github.com/spf13/viper"
)

func TestLoadConfigDerivesRedisAddressFromRedisHost(t *testing.T) {
	viper.Reset()
	t.Setenv("REDIS_HOST", "starttech-redis.example.internal")
	t.Setenv("REDIS_PORT", "6379")
	t.Setenv("MONGO_URI", "mongodb://localhost:27017")

	cfg, err := LoadConfig(t.TempDir())
	if err != nil {
		t.Fatalf("LoadConfig returned an error: %v", err)
	}

	if cfg.RedisAddr != "starttech-redis.example.internal:6379" {
		t.Errorf("unexpected Redis address: %q", cfg.RedisAddr)
	}
	if !cfg.EnableCache {
		t.Error("expected caching to be enabled when REDIS_HOST is set")
	}
	if cfg.MongoURI != "mongodb://localhost:27017" {
		t.Errorf("unexpected Mongo URI: %q", cfg.MongoURI)
	}
	if cfg.ServerPort != "8080" {
		t.Errorf("expected default port 8080, got %q", cfg.ServerPort)
	}
	if cfg.LogFormat != "json" {
		t.Errorf("expected default log format json, got %q", cfg.LogFormat)
	}
}

func TestLoadConfigRespectsExplicitCacheSetting(t *testing.T) {
	viper.Reset()
	t.Setenv("REDIS_HOST", "starttech-redis.example.internal")
	t.Setenv("ENABLE_CACHE", "false")

	cfg, err := LoadConfig(t.TempDir())
	if err != nil {
		t.Fatalf("LoadConfig returned an error: %v", err)
	}
	if cfg.EnableCache {
		t.Error("expected caching to stay disabled when ENABLE_CACHE=false")
	}
}
