package ws

import (
	"context"
	"crypto/x509"
	"net"
)

// TrustForTest makes Dial trust roots in place of the system's until the returned function runs.
func TrustForTest(roots *x509.CertPool) func() {
	testRoots = roots
	return func() { testRoots = nil }
}

// DialForTest makes Dial open its connections with dial until the returned function runs.
func DialForTest(dial func(context.Context, string, string) (net.Conn, error)) func() {
	saved := dialContext
	dialContext = dial
	return func() { dialContext = saved }
}
