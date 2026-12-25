package main

import (
	"testing"
)

func TestOSTACompressionAndLimits(t *testing.T) {
	b, err := encodeOSTA("ARCHIVE_2026", 32)
	if err != nil {
		t.Fatal(err)
	}
	if got := decodeOSTA(b); got != "ARCHIVE_2026" {
		t.Fatalf("got %q", got)
	}
	// 30 ASCII ok, 31 rejected
	if _, err := encodeOSTA("123456789012345678901234567890", 32); err != nil {
		t.Fatalf("30 ASCII should pass: %v", err)
	}
	if _, err := encodeOSTA("1234567890123456789012345678901", 32); err == nil {
		t.Fatal("31 ASCII should fail")
	}
	// Chinese 15 chars ok, 16 rejected
	zh15 := "雪豹蓝光冷备份二〇二六年度归档"
	if _, err := encodeOSTA(zh15, 32); err != nil {
		t.Fatalf("15 CJK should pass: %v", err)
	}
	bzh, _ := encodeOSTA(zh15, 32)
	if got := decodeOSTA(bzh); got != zh15 {
		t.Fatalf("zh roundtrip got %q want %q", got, zh15)
	}
	if _, err := encodeOSTA(zh15+"盘", 32); err == nil {
		t.Fatal("16 CJK should fail")
	}
}

func TestUDFCRC16(t *testing.T) {
	got := udfCRC16([]byte("123456789"))
	// Standard XMODEM / ECMA-167 CRC-16 of "123456789" is 0x31C3
	if got != 0x31C3 {
		t.Fatalf("crc16 got 0x%04X want 0x31C3", got)
	}
}

func TestSanitizeISO9660(t *testing.T) {
	if got := sanitizeISO9660Label("my-disc 2026!"); got != "MY_DISC_2026" {
		t.Fatalf("got %q", got)
	}
	if got := sanitizeISO9660Label("中文盘"); got != "SNOWLEOPARD" {
		t.Fatalf("got %q", got)
	}
}
