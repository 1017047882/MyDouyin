package companiond

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"time"

	"douyin/internal/bili"
	"douyin/internal/dy"
	"douyin/internal/live"
	"douyin/internal/live/livehub"
)

var roomPattern = regexp.MustCompile("^[a-zA-Z0-9_-]{1,64}$")

type iptv struct {
	dir, key string
	mu       sync.Mutex
	expires  time.Time
	rooms    []live.Channel
}

func (v *iptv) sign(value string) string {
	mac := hmac.New(sha256.New, []byte(v.key))
	mac.Write([]byte("iptv-v1/" + value))
	return hex.EncodeToString(mac.Sum(nil)[:16])
}

func (s *Server) registerIPTV(m *http.ServeMux) {
	v := &iptv{dir: filepath.Join(s.dataDir, "Douyin"), key: s.adminToken}
	m.HandleFunc("GET /admin/api/iptv", s.requireAdmin(v.settings))
	m.HandleFunc("PUT /admin/api/iptv", s.requireAdmin(v.settings))
	m.HandleFunc("GET /iptv/{key}/{list}", v.playlist)
	m.HandleFunc("GET /iptv/{key}/{platform}/{room}", v.play)
}

func (v *iptv) settings(w http.ResponseWriter, r *http.Request) {
	v.mu.Lock()
	defer v.mu.Unlock()
	file := filepath.Join(v.dir, "iptv-rooms.json")
	var channels []live.Channel
	if r.Method == "PUT" {
		var input struct {
			Rooms string `json:"rooms"`
		}
		if decodeAdminJSON(r, &input) != nil || len(input.Rooms) > 16384 {
			writeAdminError(w, 400, "频道列表格式错误")
			return
		}
		for _, row := range strings.Split(input.Rooms, "\n") {
			f := strings.Fields(row)
			if len(f) == 0 {
				continue
			}
			if len(f) < 2 || !live.IsLivePlatform(live.Platform(f[0])) || !roomPattern.MatchString(f[1]) {
				writeAdminError(w, 400, "每行填写平台、房间号和可选名称")
				return
			}
			channels = append(channels, live.Channel{Platform: live.Platform(f[0]), RoomID: f[1], Name: strings.Join(f[2:], " ")})
		}
		data, _ := json.Marshal(channels)
		if os.WriteFile(file+".tmp", data, 0600) != nil || os.Rename(file+".tmp", file) != nil {
			writeAdminError(w, 500, "保存失败")
			return
		}
		v.expires = time.Time{}
	} else if data, err := os.ReadFile(file); err == nil {
		json.Unmarshal(data, &channels)
	}
	var rows []string
	for _, ch := range channels {
		rows = append(rows, strings.TrimSpace(string(ch.Platform)+" "+ch.RoomID+" "+ch.Name))
	}
	writeAdminJSON(w, 200, map[string]string{"path": "/iptv/" + v.sign("playlist") + "/", "rooms": strings.Join(rows, "\n")})
}

func (v *iptv) channels() []live.Channel {
	v.mu.Lock()
	defer v.mu.Unlock()
	if time.Now().Before(v.expires) {
		return v.rooms
	}
	var rooms []live.Channel
	if data, err := os.ReadFile(filepath.Join(v.dir, "iptv-rooms.json")); err == nil {
		json.Unmarshal(data, &rooms)
	}
	if store, err := live.NewFollowStore(filepath.Join(v.dir, "live-follows.json")); err == nil {
		rooms = append(rooms, store.List()...)
	}
	client, err := dy.NewAt(v.dir, http.DefaultTransport.(*http.Transport).Clone())
	if err == nil {
		add := func(videos []dy.Video, group string) {
			for _, video := range videos {
				if video.Live != nil && !video.Live.Ended {
					rooms = append(rooms, live.Channel{Platform: live.PlatformDouyin, RoomID: video.Live.WebRID, Name: video.Author, Group: group})
				}
			}
		}
		if _, err := os.Stat(filepath.Join(v.dir, "cookies.json")); err == nil {
			if followed, err := client.FollowLive(); err == nil {
				add(followed, "抖音关注")
			}
		}
		if hot, err := client.LiveRooms()(); err == nil {
			add(hot, "抖音热门")
		}
	}
	v.rooms = rooms
	v.expires = time.Now().Add(time.Minute)
	return rooms
}

func (v *iptv) playlist(w http.ResponseWriter, r *http.Request) {
	if !hmac.Equal([]byte(r.PathValue("key")), []byte(v.sign("playlist"))) {
		http.NotFound(w, r)
		return
	}
	list := r.PathValue("list")
	switch list {
	case "all.m3u", "live.m3u", "douyin.m3u", "follow.m3u":
	default:
		http.NotFound(w, r)
		return
	}
	rooms := v.channels()
	var out strings.Builder
	out.WriteString("#EXTM3U\n")
	seen := map[string]bool{}
	for _, ch := range rooms {
		if !live.IsLivePlatform(ch.Platform) || !roomPattern.MatchString(ch.RoomID) {
			continue
		}
		if list == "douyin.m3u" && ch.Platform != live.PlatformDouyin || list == "follow.m3u" && ch.Group == "抖音热门" {
			continue
		}
		id := string(ch.Platform) + "/" + ch.RoomID
		if seen[id] {
			continue
		}
		seen[id] = true
		name := strings.Join(strings.Fields(ch.Name), " ")
		if name == "" {
			name = id
		}
		group := string(ch.Platform)
		if ch.Group == "抖音热门" || ch.Group == "抖音关注" {
			group = ch.Group
		}
		fmt.Fprintf(&out, "#EXTINF:-1 tvg-id=%q group-title=%q,%s\nhttp://%s/iptv/%s/%s\n", id, group, name, r.Host, v.sign(id), id)
	}
	if len(seen) == 0 && list != "follow.m3u" {
		http.Error(w, "no available rooms", 503)
		return
	}
	w.Header().Set("Content-Type", "audio/x-mpegurl; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	fmt.Fprint(w, out.String())
}

func (v *iptv) play(w http.ResponseWriter, r *http.Request) {
	platform, room := live.Platform(r.PathValue("platform")), r.PathValue("room")
	if !live.IsLivePlatform(platform) || !roomPattern.MatchString(room) || !hmac.Equal([]byte(r.PathValue("key")), []byte(v.sign(string(platform)+"/"+room))) {
		http.NotFound(w, r)
		return
	}
	client, err := dy.NewAt(v.dir, http.DefaultTransport.(*http.Transport).Clone())
	if err != nil {
		http.Error(w, "client unavailable", 503)
		return
	}
	hub, err := livehub.New(livehub.Config{Douyin: client, Bili: bili.New(bili.Config{ProfileDir: v.dir, Direct: true})})
	if err != nil {
		http.Error(w, "hub unavailable", 503)
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 18*time.Second)
	defer cancel()
	plan, err := hub.ResolveStream(ctx, live.StreamRequest{Platform: platform, RoomID: room})
	target, e := url.Parse(plan.HlsURL)
	if err != nil || e != nil || target.Hostname() == "" || (target.Scheme != "https" && target.Scheme != "http") {
		http.Error(w, "no active HLS stream", 503)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	http.Redirect(w, r, target.String(), http.StatusFound)
}
