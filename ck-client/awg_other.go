//go:build !windows

package main

import "errors"

func startAWG(p *Profile, logf func(string, ...any)) (Outbound, func(), error) {
	return nil, nil, errors.New("AmneziaWG is only available on Windows in this app")
}
