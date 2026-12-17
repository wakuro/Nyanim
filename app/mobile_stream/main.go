// Le moteur reste dans le processus de l'application. Seuls le démarrage et
// l'arrêt passent par FFI. Le lecteur utilise ensuite HTTP Range sur loopback.
package main

import "C"
import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/anacrolix/torrent"
	"github.com/anacrolix/torrent/metainfo"
	"github.com/anacrolix/torrent/storage"
)

func main() {}

var sessions sync.Map

type session struct {
	key      []byte
	dir      string
	client   *torrent.Client
	server   *http.Server
	files    sync.Map
	prepare  sync.Mutex
	active   sync.RWMutex
	closed   bool
	warm     sync.WaitGroup
	shutdown context.CancelFunc
	lifetime context.Context
}

//export NyanimStart
func NyanimStart(secret, temp *C.char) C.int {
	key := C.GoString(secret)
	if len(key) < 32 {
		return 0
	}
	root := filepath.Join(C.GoString(temp), "nyanim-streams")
	if os.MkdirAll(root, 0700) != nil {
		return 0
	}
	dir, err := os.MkdirTemp(root, "session-")
	if err != nil {
		return 0
	}
	ok := false
	defer func() {
		if !ok {
			os.RemoveAll(dir)
		}
	}()
	cfg := torrent.NewDefaultClientConfig()
	cfg.ListenPort = 0
	cfg.NoDefaultPortForwarding = true
	cfg.AcceptPeerConnections = false
	cfg.DisableWebtorrent = true
	cfg.DisableWebseeds = true
	cfg.NoUpload = true
	cfg.EstablishedConnsPerTorrent = 24
	cfg.DefaultStorage = storage.NewFileOpts(storage.NewFileClientOpts{
		ClientBaseDir: dir, DisableMmap: true,
		TorrentDirMaker: func(base string, _ *metainfo.Info, h metainfo.Hash) string { return filepath.Join(base, h.HexString()) },
	})
	cl, err := torrent.NewClient(cfg)
	if err != nil {
		return 0
	}
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		cl.Close()
		return 0
	}
	port := listener.Addr().(*net.TCPAddr).Port
	s := &session{key: []byte(key), client: cl, dir: dir}
	s.lifetime, s.shutdown = context.WithCancel(context.Background())
	s.server = &http.Server{Handler: s.track(s), ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 10 * time.Second, IdleTimeout: 30 * time.Second, MaxHeaderBytes: 8192}
	sessions.Store(port, s)
	go s.server.Serve(listener)
	ok = true
	return C.int(port)
}

//export NyanimStop
func NyanimStop(port C.int) {
	if value, ok := sessions.LoadAndDelete(int(port)); ok {
		s := value.(*session)
		go func() {
			s.shutdown()
			s.stopServing()
			s.warm.Wait()
			s.client.Close()
			os.RemoveAll(s.dir)
		}()
	}
}

// Close annule les lectures HTTP mais n'attend pas le retour des handlers.
// Garder les fichiers et le client en vie jusqu'au dernier reader.Close().
func (s *session) track(h http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		s.active.RLock()
		defer s.active.RUnlock()
		if !s.closed {
			h.ServeHTTP(w, r)
		}
	})
}

func (s *session) stopServing() {
	s.server.Close()
	s.active.Lock()
	s.closed = true
	s.active.Unlock()
}

func (s *session) valid(token, value string) bool {
	stamp, digest, ok := strings.Cut(token, ".")
	expiry, err := strconv.ParseInt(stamp, 10, 64)
	if !ok || err != nil || expiry < time.Now().Unix() {
		return false
	}
	h := hmac.New(sha256.New, s.key)
	io.WriteString(h, value+"."+stamp)
	return hmac.Equal([]byte(digest), []byte(hex.EncodeToString(h.Sum(nil))))
}

func (s *session) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.Method == "POST" && r.URL.Path == "/streams" {
		data, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 8192))
		if err != nil || !s.valid(r.Header.Get("X-Anima-Signature"), string(data)) {
			w.WriteHeader(403)
			return
		}
		s.open(w, r, data)
		return
	}
	id, ok := strings.CutPrefix(r.URL.Path, "/streams/")
	if !ok || (r.Method != "HEAD" && r.Method != "GET") || !s.valid(r.URL.Query().Get("token"), id) {
		w.WriteHeader(403)
		return
	}
	value, ok := s.files.Load(id)
	if !ok {
		w.WriteHeader(404)
		return
	}
	file := value.(*torrent.File)
	reader := file.NewReader()
	defer reader.Close()
	reader.SetContext(r.Context())
	reader.SetReadahead(12 << 20)
	w.Header().Set("Content-Type", formats[strings.ToLower(filepath.Ext(file.Path()))])
	http.ServeContent(w, r, "", time.Time{}, reader)
}

func (s *session) open(w http.ResponseWriter, r *http.Request, data []byte) {
	var q request
	if json.Unmarshal(data, &q) != nil {
		w.WriteHeader(400)
		return
	}
	spec, err := torrent.TorrentSpecFromMagnetUri(q.Magnet)
	if err != nil || spec.InfoHash.IsZero() {
		w.WriteHeader(400)
		return
	}
	spec.Webseeds = nil
	spec.Sources = nil
	s.prepare.Lock()
	defer s.prepare.Unlock()
	ctx, cancel := context.WithTimeout(r.Context(), 40*time.Second)
	defer cancel()
	if ctx.Err() != nil {
		return
	}
	t, created, err := s.client.AddTorrentSpec(spec)
	if err != nil {
		w.WriteHeader(422)
		return
	}
	keep := false
	defer func() {
		if created && !keep {
			t.Drop()
		}
	}()
	select {
	case <-ctx.Done():
		w.WriteHeader(422)
		return
	case <-t.GotInfo():
	}
	files := t.Files()
	var videos []video
	for i, f := range files {
		if f.Length() > 0 && isVideo(f.Path()) {
			videos = append(videos, video{i, f.Path(), f.Length()})
		}
	}
	w.Header().Set("Content-Type", "application/json")
	index := pick(videos, q)
	if index < 0 {
		if len(videos) == 0 || q.FileIndex != nil {
			w.WriteHeader(422)
			return
		}
		keep = true
		w.WriteHeader(409)
		json.NewEncoder(w).Encode(map[string]any{"files": videos})
		return
	}
	file := files[index]
	// Vérifier qu'au moins une pièce de la vidéo est disponible avant d'ouvrir mpv.
	reader := file.NewReader()
	defer reader.Close()
	reader.SetContext(ctx)
	reader.SetReadahead(1 << 20)
	if _, err := io.ReadFull(reader, make([]byte, 1)); err != nil {
		w.WriteHeader(422)
		return
	}
	hash := t.InfoHash().HexString()
	id := hash
	if q.FileIndex != nil || q.Episode != 0 || q.Absolute != 0 || q.Season != 0 || q.SeasonStart != 0 {
		id += "/" + strconv.Itoa(index)
	}
	keep = true
	s.files.Store(id, file)
	// Le temps de reprise est une fraction approximative. mpv reste seul
	// responsable de la position exacte via l'index du conteneur.
	if q.Position > 0 && q.Position < 1 {
		s.warm.Go(func() {
			ctx, cancel := context.WithTimeout(s.lifetime, 10*time.Second)
			defer cancel()
			r := file.NewReader()
			defer r.Close()
			r.SetContext(ctx)
			r.SetReadahead(1 << 20)
			if _, err := r.Seek(int64(float64(file.Length())*q.Position), io.SeekStart); err == nil {
				_, _ = r.Read(make([]byte, 1))
			}
		})
	}
	json.NewEncoder(w).Encode(map[string]any{"infoHash": hash, "fileIndex": index, "name": file.Path(), "length": file.Length()})
}
