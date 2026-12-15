package main

import (
	"context"
	"encoding/json"
	"io"
	"log"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"

	"github.com/gorilla/websocket"
)

var upgrader = websocket.Upgrader{
	CheckOrigin: func(r *http.Request) bool { return true },
}

type peer struct {
	conn    *websocket.Conn
	role    string
	writeMu sync.Mutex
}

func (p *peer) write(messageType int, data []byte) error {
	p.writeMu.Lock()
	defer p.writeMu.Unlock()
	return p.conn.WriteMessage(messageType, data)
}

type wakeRequest struct {
	MacAddress string `json:"macAddress"`
	Broadcast  string `json:"broadcast,omitempty"`
}

type hub struct {
	mu      sync.Mutex
	rooms   map[string]map[*peer]struct{}
	wakeMu  sync.Mutex
	waiters map[string]chan wakeRequest
	pending map[string][]wakeRequest
}

func newHub() *hub {
	return &hub{
		rooms:   make(map[string]map[*peer]struct{}),
		waiters: make(map[string]chan wakeRequest),
		pending: make(map[string][]wakeRequest),
	}
}

func (h *hub) join(room string, p *peer) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.rooms[room] == nil {
		h.rooms[room] = make(map[*peer]struct{})
	}
	h.rooms[room][p] = struct{}{}
}

func (h *hub) leave(room string, p *peer) {
	h.mu.Lock()
	defer h.mu.Unlock()
	delete(h.rooms[room], p)
	if len(h.rooms[room]) == 0 {
		delete(h.rooms, room)
	}
}

func (h *hub) broadcast(room string, sender *peer, messageType int, data []byte) {
	h.mu.Lock()
	peers := make([]*peer, 0, len(h.rooms[room]))
	for p := range h.rooms[room] {
		if p == sender {
			continue
		}
		if sender.role == "host" {
			if p.role != "host" {
				peers = append(peers, p)
			}
		} else if p.role == "host" {
			peers = append(peers, p)
		}
	}
	h.mu.Unlock()

	for _, p := range peers {
		if err := p.write(messageType, data); err != nil {
			_ = p.conn.Close()
		}
	}
}

func (h *hub) deliverWake(token string, req wakeRequest) {
	h.wakeMu.Lock()
	defer h.wakeMu.Unlock()

	if ch, ok := h.waiters[token]; ok {
		select {
		case ch <- req:
		default:
		}
		return
	}

	queue := append(h.pending[token], req)
	if len(queue) > 8 {
		queue = queue[len(queue)-8:]
	}
	h.pending[token] = queue
}

func (h *hub) waitForWake(ctx context.Context, token string, timeout time.Duration) (wakeRequest, bool) {
	h.wakeMu.Lock()
	if queue := h.pending[token]; len(queue) > 0 {
		req := queue[0]
		if len(queue) == 1 {
			delete(h.pending, token)
		} else {
			h.pending[token] = queue[1:]
		}
		h.wakeMu.Unlock()
		return req, true
	}

	ch := make(chan wakeRequest, 1)
	h.waiters[token] = ch
	h.wakeMu.Unlock()

	defer func() {
		h.wakeMu.Lock()
		if h.waiters[token] == ch {
			delete(h.waiters, token)
		}
		h.wakeMu.Unlock()
	}()

	select {
	case req := <-ch:
		return req, true
	case <-ctx.Done():
		return wakeRequest{}, false
	case <-time.After(timeout):
		return wakeRequest{}, false
	}
}

func (h *hub) handleSignal(w http.ResponseWriter, r *http.Request) {
	room := r.URL.Query().Get("room")
	if len(room) < 16 {
		http.Error(w, "invalid room", http.StatusBadRequest)
		return
	}

	conn, err := upgrader.Upgrade(w, r, nil)
	if err != nil {
		return
	}
	conn.SetReadLimit(32 << 20)

	role := r.URL.Query().Get("role")
	if role == "" {
		role = "client"
	}
	p := &peer{conn: conn, role: role}
	h.join(room, p)
	defer func() {
		h.leave(room, p)
		_ = conn.Close()
	}()

	for {
		messageType, data, err := conn.ReadMessage()
		if err != nil {
			return
		}
		h.broadcast(room, p, messageType, data)
	}
}

func (h *hub) handleWakeGet(w http.ResponseWriter, r *http.Request) {
	token := r.PathValue("token")
	if len(token) < 16 {
		http.Error(w, "invalid token", http.StatusBadRequest)
		return
	}

	req, ok := h.waitForWake(r.Context(), token, 55*time.Second)
	if !ok {
		w.WriteHeader(http.StatusNoContent)
		return
	}

	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(req)
}

func (h *hub) handleWakePost(w http.ResponseWriter, r *http.Request) {
	token := r.PathValue("token")
	if len(token) < 16 {
		http.Error(w, "invalid token", http.StatusBadRequest)
		return
	}

	var body struct {
		MacAddress string `json:"macAddress"`
		Broadcast  string `json:"broadcast"`
	}
	if err := json.NewDecoder(io.LimitReader(r.Body, 4096)).Decode(&body); err != nil {
		http.Error(w, "invalid body", http.StatusBadRequest)
		return
	}

	mac, ok := normalizeMAC(body.MacAddress)
	if !ok {
		http.Error(w, "invalid mac address", http.StatusBadRequest)
		return
	}
	broadcast := body.Broadcast
	if broadcast == "" {
		broadcast = "255.255.255.255"
	}

	h.deliverWake(token, wakeRequest{MacAddress: mac, Broadcast: broadcast})
	w.WriteHeader(http.StatusAccepted)
}

func normalizeMAC(value string) (string, bool) {
	cleaned := strings.NewReplacer(":", "", "-", "", ".", "", " ", "").Replace(value)
	if len(cleaned) != 12 {
		return "", false
	}
	for _, r := range cleaned {
		isDigit := r >= '0' && r <= '9'
		isHex := (r >= 'a' && r <= 'f') || (r >= 'A' && r <= 'F')
		if !isDigit && !isHex {
			return "", false
		}
	}
	var builder strings.Builder
	for i := 0; i < 12; i += 2 {
		if i > 0 {
			builder.WriteByte(':')
		}
		builder.WriteString(strings.ToUpper(cleaned[i : i+2]))
	}
	return builder.String(), true
}

func main() {
	h := newHub()
	mux := http.NewServeMux()

	mux.HandleFunc("/healthz", func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte("ok"))
	})
	mux.HandleFunc("/v1/signal", h.handleSignal)
	mux.HandleFunc("GET /v1/wake/{token}", h.handleWakeGet)
	mux.HandleFunc("POST /v1/wake/{token}", h.handleWakePost)

	addr := os.Getenv("LISTEN_ADDR")
	if addr == "" {
		addr = ":8080"
	}

	server := &http.Server{
		Addr:              addr,
		Handler:           mux,
		ReadHeaderTimeout: 10 * time.Second,
	}
	log.Printf("sightline signaling listening on %s", addr)
	log.Fatal(server.ListenAndServe())
}
