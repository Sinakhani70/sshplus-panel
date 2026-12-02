package main

import "sync/atomic"

// activeTCP counts the TCP flows that are open right now (shown as "Active connections").
var activeTCP atomic.Int64
