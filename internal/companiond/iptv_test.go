package companiond

import (
	"douyin/internal/live"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestIPTV(t *testing.T) {
	v := iptv{key: "test", expires: time.Now().Add(time.Minute), rooms: []live.Channel{{Platform: live.PlatformDouyin, RoomID: "123", Name: "a\n#EXTINF:bad", Group: "抖音热门"}, {Platform: live.PlatformDouyin, RoomID: "123", Group: "抖音热门"}, {Platform: live.PlatformBili, RoomID: "88"}}}
	for list, want := range map[string]int{"all.m3u": 2, "follow.m3u": 1, "douyin.m3u": 1} {
		r := httptest.NewRequest("GET", "http://nas/iptv/", nil)
		r.SetPathValue("list", list)
		w := httptest.NewRecorder()
		v.playlist(w, r)
		if w.Code != 404 {
			t.Fatal("unsigned request accepted")
		}
		r.SetPathValue("key", v.sign("playlist"))
		w = httptest.NewRecorder()
		v.playlist(w, r)
		if strings.Count(w.Body.String(), "\n#EXTINF:") != want || w.Code != 200 {
			t.Fatal(w.Body.String())
		}
	}
}
