// Reference-interoperability tests for the Snell client. This is a SEPARATE module on purpose:
// mihomo (the reference implementation) is GPL-3.0 and has a large dependency tree, so it must not
// become a dependency of the CK Client module or end up in the shipped binaries.
// Run:  cd ck-client/snell/interop && go test ./...
module ckclient-interop

go 1.26.3

require (
	ckclient v0.0.0
	github.com/metacubex/mihomo v1.19.35-0.20261130104208-faf5a5e0a2d7
)

require (
	github.com/metacubex/chacha v0.1.5 // indirect
	github.com/metacubex/sing v0.5.9 // indirect
	github.com/xjasonlyu/tun2socks/v2 v2.7.0 // indirect
	gitlab.com/go-extension/aes-ccm v0.0.0-20230221065045-e58665ef23c7 // indirect
	golang.org/x/crypto v0.59.0 // indirect
	golang.org/x/sys v0.50.0 // indirect
	gopkg.in/yaml.v3 v3.0.1 // indirect
)

replace ckclient => ../..
