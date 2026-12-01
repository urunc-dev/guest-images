// Resolve a host name and print "<name> OK". urunc's tests run it to check
// that a guest can reach a DNS server through the network urunc sets up.
package main

import (
	"context"
	"fmt"
	"net"
	"os"
	"time"
)

func main() {
	name := "github.com"
	if len(os.Args) > 1 {
		name = os.Args[1]
	}
	if err := check(name); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func check(name string) error {
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	addrs, err := net.DefaultResolver.LookupHost(ctx, name)
	if err != nil {
		return fmt.Errorf("%s FAILED: %v", name, err)
	}
	for _, a := range addrs {
		if net.ParseIP(a) == nil {
			return fmt.Errorf("%s FAILED: bad address %q", name, a)
		}
	}
	fmt.Printf("%s OK\n", name)
	return nil
}
