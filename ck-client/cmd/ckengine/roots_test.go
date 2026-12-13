package main

import (
	"crypto/x509"
	"testing"
)

// With no system certificate store (as on Android for a linux build) the pool must still hold the fallback roots.
func TestFallbackRoots(t *testing.T) {
	t.Setenv("SSL_CERT_FILE", "/nonexistent")
	t.Setenv("SSL_CERT_DIR", "/nonexistent")
	pool, err := x509.SystemCertPool()
	if err != nil {
		t.Fatal(err)
	}
	if n := len(pool.Subjects()); n < 50 { //nolint:staticcheck
		t.Fatalf("only %d roots", n)
	}
}
