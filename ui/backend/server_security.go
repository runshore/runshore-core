package main

// server_security.go -- who may call the backend (V1 fix, 2026-10-07).
//
// Before: r.Run(":8080") listened on EVERY network interface and
// cors.Default() accepted requests from ANY web page, with no
// authentication -- anyone on the same network, or any page open in the
// browser, could change credentials or call deploy/destroy.
//
// Now: listen on loopback only (IPv4 and IPv6 -- Node and browsers may
// resolve "localhost" to either) and accept browser calls only from the
// platform UI. Requests without an Origin header (curl, the Node proxy)
// are unaffected by CORS.
//
// Overrides (explicit opt-in only):
//   BACKEND_LISTEN        comma-separated listen addresses, e.g. "0.0.0.0:8080"
//   BACKEND_CORS_ORIGINS  extra allowed origins, comma-separated

import (
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/gin-contrib/cors"
	"github.com/gin-gonic/gin"
)

var defaultAllowedOrigins = []string{
	"http://localhost:5173",
	"http://127.0.0.1:5173",
	"http://localhost:9999",
	"http://127.0.0.1:9999",
}

func splitList(v string) []string {
	var out []string
	for _, p := range strings.Split(v, ",") {
		if p = strings.TrimSpace(p); p != "" {
			out = append(out, p)
		}
	}
	return out
}

func allowedOrigins() []string {
	return append(append([]string{}, defaultAllowedOrigins...), splitList(os.Getenv("BACKEND_CORS_ORIGINS"))...)
}

func corsMiddleware() gin.HandlerFunc {
	return cors.New(cors.Config{
		AllowOrigins:  allowedOrigins(),
		AllowMethods:  []string{"GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"},
		AllowHeaders:  []string{"Origin", "Content-Length", "Content-Type", "Accept", "Authorization", "X-Requested-With", "Cache-Control"},
		ExposeHeaders: []string{"Content-Length", "Content-Disposition"},
		MaxAge:        12 * time.Hour,
	})
}

func listenAddrs() []string {
	if v := splitList(os.Getenv("BACKEND_LISTEN")); len(v) > 0 {
		return v
	}
	return []string{"127.0.0.1:8080", "[::1]:8080"}
}

// runServer serves h on every listen address. The first address is
// required; later ones (e.g. IPv6 loopback) are best effort.
func runServer(h http.Handler) error {
	addrs := listenAddrs()
	errc := make(chan error, len(addrs))
	for i, a := range addrs {
		ln, err := net.Listen("tcp", a)
		if err != nil {
			if i == 0 {
				return fmt.Errorf("cannot listen on %s: %w", a, err)
			}
			log.Printf("[server] optional listen address %s unavailable: %v", a, err)
			continue
		}
		log.Printf("[server] listening on %s", a)
		go func(l net.Listener) { errc <- http.Serve(l, h) }(ln)
	}
	return <-errc
}
