package netinfo

import (
	"bytes"
	"image"
	"image/png"
	"net"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

// dialTo ignores the requested address and connects to a local test server, standing in for the tunnel.
func dialTo(addr string) DialFn {
	return func(string) (net.Conn, error) { return net.Dial("tcp", addr) }
}

func TestFetchIPInfo(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Host != "ip-api.com" {
			t.Errorf("host %q", r.Host)
		}
		w.Write([]byte(`{"status":"success","country":"Türkiye","countryCode":"TR","regionName":"Istanbul","city":"Istanbul","lat":41.01,"lon":28.95,"timezone":"Europe/Istanbul","isp":"Fiba","org":"Fiba Cloud","as":"AS44382 Fiba","query":"155.103.69.51"}`))
	}))
	defer srv.Close()
	ip, err := FetchIPInfo(dialTo(srv.Listener.Addr().String()))
	if err != nil || ip.IP != "155.103.69.51" || ip.CC != "TR" || ip.City != "Istanbul" || ip.ISP != "Fiba" {
		t.Fatalf("%+v %v", ip, err)
	}
}

func TestFetchIPInfoFailureMessage(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte(`{"status":"fail","message":"reserved range"}`))
	}))
	defer srv.Close()
	if _, err := FetchIPInfo(dialTo(srv.Listener.Addr().String())); err == nil {
		t.Fatal("want an error")
	}
}

func TestUnlockClassification(t *testing.T) {
	for code, want := range map[int]string{200: "ok", 302: "ok", 403: "blocked", 451: "blocked", 404: "failed", 500: "failed"} {
		if got := ClassifyStatus(code); got != want {
			t.Errorf("%d: %s, want %s", code, got, want)
		}
	}
}

func TestHTTPGetThroughDial(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(451)
		w.Write([]byte("nope"))
	}))
	defer srv.Close()
	st, body, _, err := HTTPGet(dialTo(srv.Listener.Addr().String()), "svc.example", "/x", false, 5*time.Second)
	if err != nil || st != 451 || string(body) != "nope" {
		t.Fatalf("%d %q %v", st, body, err)
	}
}

func TestFetchFlag(t *testing.T) {
	var buf bytes.Buffer
	png.Encode(&buf, image.NewRGBA(image.Rect(0, 0, 80, 53)))
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/w80/tr.png" {
			t.Errorf("path %s", r.URL.Path)
		}
		w.Write(buf.Bytes())
	}))
	defer srv.Close()
	img, err := FetchFlag(dialTo(srv.Listener.Addr().String()), "TR", false)
	if err != nil || img.Bounds().Dx() != 80 {
		t.Fatalf("%v %v", img, err)
	}
	if _, err := FetchFlag(dialTo(srv.Listener.Addr().String()), "", false); err == nil {
		t.Fatal("empty code must fail")
	}
}
