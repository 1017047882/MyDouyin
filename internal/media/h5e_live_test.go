package media

import (
	"bytes"
	"testing"
)

func TestH5EEPBAndMiddleRestore(t *testing.T) {
	// The worker returns RBSP; the decoder needs EBSP, and the 16 source bytes
	// in the middle of each slice must be copied back.
	origRBSP := make([]byte, 96)
	for i := range origRBSP {
		origRBSP[i] = byte(i + 1)
	}
	decRBSP := make([]byte, 96)
	for i := range decRBSP {
		decRBSP[i] = byte(255 - i)
	}
	got := h5ePostProcessVideoNAL(h5eInsertEPB(origRBSP), h5eInsertEPB(decRBSP))
	wantRBSP := append([]byte(nil), decRBSP...)
	mid := len(decRBSP) / 2
	copy(wantRBSP[mid:mid+16], origRBSP[mid:mid+16])
	if gotRBSP := h5eUnEPB(got); !bytes.Equal(gotRBSP, wantRBSP) {
		t.Fatalf("got RBSP %x want %x", gotRBSP, wantRBSP)
	}
	if !bytes.Equal(h5eInsertEPB(wantRBSP), got) {
		t.Fatalf("result is not EBSP")
	}
}

func TestH5ENormalizeSPSReservedBits(t *testing.T) {
	in := []byte{0x67, 0x64, 0x02, 0x28, 0xac}
	got := h5eNormalizeSPS(in)
	want := []byte{0x67, 0x64, 0x00, 0x28, 0xac}
	if !bytes.Equal(got, want) {
		t.Fatalf("got %x want %x", got, want)
	}
	if in[2] != 0x02 {
		t.Fatalf("normalize mutated its input")
	}
}
