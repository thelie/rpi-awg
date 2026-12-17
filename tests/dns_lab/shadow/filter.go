package main

import (
	"golang.org/x/net/dns/dnsmessage"
	"net/netip"
	"strings"
)

func public(a netip.Addr) bool {
	a = a.Unmap()
	if !a.IsGlobalUnicast() || a.IsPrivate() {
		return false
	}
	for _, prefix := range []string{"0.0.0.0/8", "100.64.0.0/10", "192.0.0.0/24", "192.0.2.0/24", "192.88.99.0/24", "198.18.0.0/15", "198.51.100.0/24", "203.0.113.0/24", "240.0.0.0/4", "2001:db8::/32", "2001::/23", "3fff::/20"} {
		if netip.MustParsePrefix(prefix).Contains(a) {
			return false
		}
	}
	return a.Is4() || netip.MustParsePrefix("2000::/3").Contains(a)
}

func sample(data []byte) (string, byte) {
	var m dnsmessage.Message
	if m.Unpack(data) != nil || !m.Response || m.Truncated || m.RCode != 0 || m.OpCode != 0 || len(m.Questions) != 1 {
		return "", 0
	}
	q := m.Questions[0]
	if q.Class != 1 || (q.Type != 1 && q.Type != 28) {
		return "", 0
	}
	host := strings.TrimSuffix(strings.ToLower(q.Name.String()), ".")
	parts := strings.Split(host, ".")
	if len(host) > 253 || len(parts) < 2 {
		return "", 0
	}
	last := parts[len(parts)-1]
	switch last {
	case "lan", "home", "arpa", "localhost", "local", "internal", "corp", "invalid", "onion", "test", "example", "localdomain", "intranet":
		return "", 0
	}
	if strings.Trim(last, "0123456789") == "" {
		return "", 0
	}
	for _, p := range parts {
		if len(p) == 0 || len(p) > 63 || p[0] == '-' || p[len(p)-1] == '-' {
			return "", 0
		}
		for _, c := range p {
			if !(c >= 'a' && c <= 'z' || c >= '0' && c <= '9' || c == '-') {
				return "", 0
			}
		}
	}
	found := false
	for _, ans := range m.Answers {
		if ans.Header.Class != 1 {
			return "", 0
		}
		switch r := ans.Body.(type) {
		case *dnsmessage.AResource:
			if !public(netip.AddrFrom4(r.A)) {
				return "", 0
			}
		case *dnsmessage.AAAAResource:
			if !public(netip.AddrFrom16(r.AAAA)) {
				return "", 0
			}
		default:
			continue
		}
		found = found || ans.Header.Type == q.Type
	}
	if !found {
		return "", 0
	}
	return host, byte(q.Type)
}
