package config

import (
	"net"
	"os"
	"strings"

	"github.com/spf13/viper"
)

// Config stores all configuration of the application.
type Config struct {
	ServerPort         string   `mapstructure:"PORT"`
	MongoURI           string   `mapstructure:"MONGO_URI"`
	DBName             string   `mapstructure:"DB_NAME"`
	JWTSecretKey       string   `mapstructure:"JWT_SECRET_KEY"`
	JWTExpirationHours int      `mapstructure:"JWT_EXPIRATION_HOURS"`
	EnableCache        bool     `mapstructure:"ENABLE_CACHE"`
	RedisAddr          string   `mapstructure:"REDIS_ADDR"`
	RedisHost          string   `mapstructure:"REDIS_HOST"`
	RedisPort          string   `mapstructure:"REDIS_PORT"`
	RedisPassword      string   `mapstructure:"REDIS_PASSWORD"`
	LogLevel           string   `mapstructure:"LOG_LEVEL"`
	LogFormat          string   `mapstructure:"LOG_FORMAT"`
	CookieDomains      []string `mapstructure:"COOKIE_DOMAINS"`
	SecureCookie       bool     `mapstructure:"SECURE_COOKIE"`
	AllowedOrigins     []string `mapstructure:"ALLOWED_ORIGINS"`
}

// LoadConfig reads configuration from file or environment variables.
func LoadConfig(path string) (config Config, err error) {
	viper.AddConfigPath(path)
	viper.SetConfigName(".env")
	viper.SetConfigType("env")

	viper.AutomaticEnv()

	// Bind every key explicitly so values supplied only as environment
	// variables (the Kubernetes deployment case) are honoured by Unmarshal.
	for _, key := range []string{
		"PORT", "MONGO_URI", "DB_NAME", "JWT_SECRET_KEY", "JWT_EXPIRATION_HOURS",
		"ENABLE_CACHE", "REDIS_ADDR", "REDIS_HOST", "REDIS_PORT", "REDIS_PASSWORD",
		"LOG_LEVEL", "LOG_FORMAT", "COOKIE_DOMAINS", "SECURE_COOKIE", "ALLOWED_ORIGINS",
	} {
		_ = viper.BindEnv(key)
	}

	// Set default values
	viper.SetDefault("PORT", "8080")
	viper.SetDefault("DB_NAME", "much_todo_db")
	viper.SetDefault("REDIS_PORT", "6379")
	viper.SetDefault("LOG_FORMAT", "json")
	viper.SetDefault("LOG_LEVEL", "INFO")
	viper.SetDefault("ENABLE_CACHE", false)
	viper.SetDefault("JWT_EXPIRATION_HOURS", 72)
	viper.SetDefault("COOKIE_DOMAINS", []string{"localhost"})
	viper.SetDefault("SECURE_COOKIE", false)
	viper.SetDefault("ALLOWED_ORIGINS", []string{"http://localhost:5173"})

	err = viper.ReadInConfig()
	if err != nil {
		if _, ok := err.(viper.ConfigFileNotFoundError); !ok {
			return
		}
	}

	err = viper.Unmarshal(&config)
	if err != nil {
		return
	}

	// REDIS_HOST is the primary way to point the API at ElastiCache. When it is
	// set and REDIS_ADDR is not, the address is derived from host and port and
	// caching is switched on unless ENABLE_CACHE was explicitly provided.
	if config.RedisHost != "" && config.RedisAddr == "" {
		config.RedisAddr = net.JoinHostPort(config.RedisHost, config.RedisPort)
		if v, ok := os.LookupEnv("ENABLE_CACHE"); !ok || v == "" {
			config.EnableCache = true
		}
	}

	// Manually handle comma-separated strings for slices if viper didn't split them
	if allowedOrigins := viper.GetString("ALLOWED_ORIGINS"); allowedOrigins != "" {
		parts := strings.Split(allowedOrigins, ",")
		var cleaned []string
		for _, p := range parts {
			// Trim spaces and quotes
			trimmed := strings.TrimSpace(p)
			trimmed = strings.Trim(trimmed, "\"'")
			if trimmed != "" {
				cleaned = append(cleaned, trimmed)
			}
		}
		config.AllowedOrigins = cleaned
	}

	if cookieDomains := viper.GetString("COOKIE_DOMAINS"); cookieDomains != "" {
		parts := strings.Split(cookieDomains, ",")
		var cleaned []string
		for _, p := range parts {
			// Trim spaces and quotes
			trimmed := strings.TrimSpace(p)
			trimmed = strings.Trim(trimmed, "\"'")
			if trimmed != "" {
				cleaned = append(cleaned, trimmed)
			}
		}
		config.CookieDomains = cleaned
	}

	return
}
