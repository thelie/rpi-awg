package main

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/binary"
	"golang.org/x/sys/unix"
	"net"
	"os"
	"syscall"
	"time"
)

func check(err error) {
	if err != nil {
		panic(err)
	}
}
func main() {
	time.AfterFunc(24*time.Hour, func() { os.Exit(0) })
	check(unix.Setrlimit(unix.RLIMIT_CORE, &unix.Rlimit{}))
	lo, err := net.InterfaceByName("lo")
	check(err)
	fd, err := unix.Socket(unix.AF_PACKET, unix.SOCK_DGRAM|unix.SOCK_CLOEXEC, 0)
	check(err)
	defer unix.Close(fd)
	// IPv4 loopback UDP only, no fragments, AdGuard positive replies.
	var f []unix.SockFilter
	match := func(size uint16, offset, mask, value uint32) {
		f = append(f, unix.SockFilter{Code: unix.BPF_LD | unix.BPF_ABS | size, K: offset},
			unix.SockFilter{Code: unix.BPF_ALU | unix.BPF_AND | unix.BPF_K, K: mask},
			unix.SockFilter{Code: unix.BPF_JMP | unix.BPF_JEQ | unix.BPF_K, K: value, Jt: 1},
			unix.SockFilter{Code: unix.BPF_RET | unix.BPF_K})
	}
	match(unix.BPF_B, 0, 255, 0x45)
	match(unix.BPF_H, 6, 0x3fff, 0)
	match(unix.BPF_B, 9, 255, 17)
	for _, off := range []uint32{12, 16} {
		match(unix.BPF_W, off, 0xffffffff, 0x7f000001)
	}
	match(unix.BPF_H, 20, 65535, 3053)
	match(unix.BPF_H, 30, 0xfa0f, 0x8000)
	match(unix.BPF_H, 32, 65535, 1)
	f = append(f, unix.SockFilter{Code: unix.BPF_LD | unix.BPF_ABS | unix.BPF_H, K: 34}, unix.SockFilter{Code: unix.BPF_JMP | unix.BPF_JGT | unix.BPF_K, Jt: 1}, unix.SockFilter{Code: unix.BPF_RET}, unix.SockFilter{Code: unix.BPF_RET, K: 4096})
	check(unix.SetsockoptSockFprog(fd, unix.SOL_SOCKET, unix.SO_ATTACH_FILTER, &unix.SockFprog{Len: uint16(len(f)), Filter: &f[0]}))
	check(unix.SetsockoptInt(fd, unix.SOL_SOCKET, unix.SO_LOCK_FILTER, 1))
	check(unix.Bind(fd, &unix.SockaddrLinklayer{Protocol: 0x0800 >> 8, Ifindex: lo.Index}))
	key, err := os.ReadFile("/tmp/awg-shadow/key")
	check(err)
	check(os.Remove("/tmp/awg-shadow/key"))
	check(syscall.Setgroups(nil))
	check(syscall.Setgid(65534))
	check(syscall.Setuid(65534))
	block, err := aes.NewCipher(key)
	check(err)
	aead, err := cipher.NewGCM(block)
	check(err)
	conn, err := net.Dial("udp4", "192.168.8.145:18537")
	check(err)
	send := func(host string, kind byte) {
		nonce := make([]byte, 12)
		_, err := rand.Read(nonce)
		check(err)
		msg := binary.BigEndian.AppendUint64(nil, uint64(time.Now().Unix()))
		msg = append(msg, kind)
		conn.Write(aead.Seal(nonce, nonce, append(msg, host...), nil))
	}
	go func() {
		for {
			send("", 0)
			time.Sleep(10 * time.Second)
		}
	}()
	data := make([]byte, 4096)
	for {
		n, addr, err := unix.Recvfrom(fd, data, 0)
		if err == unix.EINTR {
			continue
		}
		check(err)
		if n < 40 || addr.(*unix.SockaddrLinklayer).Pkttype == unix.PACKET_OUTGOING || int(binary.BigEndian.Uint16(data[2:4])) != n {
			continue
		}
		if host, k := sample(data[28:n]); k != 0 {
			send(host, k)
		}
	}
}
