package companiond

import (
	"douyin/internal/live"
	"net/http/httptest"
	"net/url"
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

func TestMultiPlatformIPTV(t *testing.T) {
	rooms := []live.Channel{{Platform: live.PlatformBili, RoomID: "8", Group: "哔哩哔哩关注"}, {Platform: live.PlatformBili, RoomID: "9", Group: "哔哩哔哩热门"}}
	rooms = append(rooms, decodeDirectory(live.PlatformHuya, strings.NewReader(`{"data":{"datas":[{"profileRoom":"8","nick":"主播"}]}}`))...)
	rooms = append(rooms, decodeDirectory(live.PlatformDouyu, strings.NewReader(`{"data":{"rl":[{"rid":8,"nn":"主播"},{"rid":0}]}}`))...)
	v := iptv{key: "test", expires: time.Now().Add(time.Minute), rooms: rooms}
	for list, want := range map[string]int{"all": 4, "follow": 1, "bilibili": 2, "huya": 1, "douyu": 1} {
		r := httptest.NewRequest("GET", "http://nas/", nil)
		r.SetPathValue("list", list+".m3u")
		r.SetPathValue("key", v.sign("playlist"))
		w := httptest.NewRecorder()
		v.playlist(w, r)
		if w.Code != 200 || strings.Count(w.Body.String(), "#EXTINF:") != want || list == "follow" && strings.Contains(w.Body.String(), "热门") {
			t.Fatal(list, w.Body.String())
		}
	}
}

func TestIPTVMediaHosts(t *testing.T) {
	for raw, want := range map[string]bool{
		"https://hw3.douyucdn2.cn/live":             true,
		"https://hw3.douyucdn2.cn.example.org/live": false,
		"http://127.0.0.1/":                         false,
		"https://a.bilivideo.com/":                  false,
		"https://user@a.douyucdn.cn/":               false,
		"https://a.douyucdn.cn:9090/":               false,
	} {
		u, err := url.Parse(raw)
		if err != nil || allowMedia(live.PlatformDouyu, u) != want {
			t.Error(raw)
		}
	}
}
