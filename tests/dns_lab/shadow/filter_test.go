package main

import (
	"golang.org/x/net/dns/dnsmessage"
	"testing"
)

func TestFilter(t *testing.T) {
	for _, c := range []struct {
		name string
		ip   [4]byte
		ok   bool
	}{
		{"example.com.", [4]byte{9, 9, 9, 9}, true}, {"host.lan.", [4]byte{9, 9, 9, 9}, false}, {"example.com.", [4]byte{}, false}, {"example.com.", [4]byte{192, 168, 8, 1}, false}} {
		n := dnsmessage.MustNewName(c.name)
		m := dnsmessage.Message{Header: dnsmessage.Header{Response: true}, Questions: []dnsmessage.Question{{Name: n, Type: 1, Class: 1}}, Answers: []dnsmessage.Resource{{Header: dnsmessage.ResourceHeader{Name: n, Class: 1}, Body: &dnsmessage.AResource{A: c.ip}}}}
		b, e := m.Pack()
		if e != nil {
			t.Fatal(e)
		}
		_, k := sample(b)
		if (k == 1) != c.ok {
			t.Fatal(c)
		}
	}
}
