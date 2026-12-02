package ckcore

import (
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestAPIHandler(t *testing.T) {
	fake := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte(`{"status":"success","country":"Türkiye","countryCode":"TR","regionName":"Istanbul","city":"Istanbul","timezone":"Europe/Istanbul","isp":"Fiba","org":"Fiba","as":"AS44382","query":"1.2.3.4"}`))
	}))
	defer fake.Close()
	dial := func(string) (net.Conn, error) { return net.Dial("tcp", fake.Listener.Addr().String()) }
	api := httptest.NewServer(apiHandler(dial))
	defer api.Close()
	get := func(path string) (int, map[string]any) {
		resp, err := http.Get(api.URL + path)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		b, _ := io.ReadAll(resp.Body)
		var m map[string]any
		json.Unmarshal(b, &m)
		return resp.StatusCode, m
	}
	if st, m := get("/ip"); st != 200 || m["ok"] != true || m["cc"] != "TR" || m["ip"] != "1.2.3.4" {
		t.Fatalf("/ip %d %v", st, m)
	}
	if st, _ := get("/site?host=evil.example"); st != 400 {
		t.Fatalf("a host outside the list must be refused, got %d", st)
	}
	if st, _ := get("/unlock?name=Nope"); st != 400 {
		t.Fatalf("unknown service must be refused, got %d", st)
	}
}
