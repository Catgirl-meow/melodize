#!/bin/sh
# The real companion beside the throwaway Navidrome (scripts/test-navidrome.sh),
# for the delete-from-server integration test. Never point it at production.
#
#   scripts/test-companion.sh up       start it on 127.0.0.1:$MELODIZE_TESTCOMP_PORT (4535)
#   scripts/test-companion.sh defines  print EXTRA_DEFINES for scripts/test-linux.sh
#   scripts/test-companion.sh defines android   ... for scripts/test-android.sh (10.0.2.2)
#   scripts/test-companion.sh down     stop it
#
# It shares the test server's music folder and database, so its deletes are
# real: run `scripts/test-navidrome.sh reset` afterwards. For the test it
# answers deletes by song (see integration_test/delete_from_server_test.dart):
# "Deletable 1" after 2 s, "Deletable 2" with HTTP 403, anything else normally,
# and fakes two Deezer imports (integration_test/qa_v1_18_3_test.dart):
# track 990001 adds "Shared Horizon" with a guest credit, 990002 fails.
# Needs uv (Python deps are fetched on first use). Log: $B/companion.log.
set -eu
PORT=${MELODIZE_TESTCOMP_PORT:-4535}
B=${MELODIZE_TESTND_DIR:-$HOME/.local/share/melodize-testnd}
HERE=$(cd "$(dirname "$0")" && pwd)
PIDFILE="$B/companion.pid"

running() { [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; }
key() { cat "$B/companion.key"; }

case "${1:-up}" in
up)
  [ -f "$B/data/navidrome.db" ] || { echo "run scripts/test-navidrome.sh up first" >&2; exit 1; }
  if running; then echo "companion already running (pid $(cat "$PIDFILE"))"; exit 0; fi
  [ -f "$B/companion.key" ] || od -An -tx1 -N16 /dev/urandom | tr -d ' \n' > "$B/companion.key"
  cat > "$B/companion.json" <<EOF
{"api_key": "$(key)", "music_dir": "$B/music", "navidrome_db": "$B/data/navidrome.db",
 "port": $PORT, "bind": "127.0.0.1", "analysis_cache_path": "$B/companion-analysis.db",
 "mix_cache_dir": "$B/companion-mix", "analysis_threads": 1}
EOF
  cat > "$B/companion-test.py" <<'EOF'
# Loads the companion, points it at the test config and adds the per-song
# delete behaviour the integration test relies on.
import importlib.machinery, importlib.util, os, re, sys, time
src, cfg = sys.argv[1], sys.argv[2]
sys.path.insert(0, os.path.dirname(src))
loader = importlib.machinery.SourceFileLoader("melodize_companion", src)
mod = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
loader.exec_module(mod)
mod.CONFIG_PATH = cfg
real_delete = mod._Handler._do_delete

def test_delete(self):
    m = re.match(r"^/api/songs/([^/?]+)$", self.path.split("?")[0])
    rel = self._lookup_path(m.group(1)) if m else None
    if rel and "Deletable 2" in rel:
        if self._auth():
            self._send(403, {"error": "path outside music directory"})
        return
    if rel and "Deletable 1" in rel:
        time.sleep(2)
    real_delete(self)

mod._Handler._do_delete = test_delete

# Deezer imports without Deezer: track 990001 "imports" a copy of Rock 1
# retagged as "Shared Horizon" by "Lumen Drift • Kaito Ren" (a guest credit
# the Deezer track didn't have), 990002 fails. Other tracks go to the real
# handler.
import json as _json, subprocess, threading, uuid
music = _json.load(open(cfg))["music_dir"]
real_start = mod._Handler._handle_download_start

def fake_import(job_id, track):
    time.sleep(3)
    job = mod._jobs[job_id]
    if track == "990002":
        job.update(status="error", error="no file was created")
        return
    out_dir = os.path.join(music, "Imports")
    os.makedirs(out_dir, exist_ok=True)
    out = os.path.join(out_dir, "01 - Shared Horizon.mp3")
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i",
                    os.path.join(music, "Test Artist/Rock Album/01 - Rock 1.mp3"),
                    "-c", "copy", "-map_metadata", "-1",
                    "-metadata", "title=Shared Horizon",
                    "-metadata", "artist=Lumen Drift • Kaito Ren",
                    "-metadata", "album_artist=Lumen Drift",
                    "-metadata", "album=Imports", "-metadata", "track=1", out],
                   check=True)
    job.update(status="done", path=out)

def test_download_start(self):
    try:
        body = self._body()
    except Exception:
        return real_start(self)
    m = re.search(r"/track/(99000[12])$", str(body.get("url", "")))
    if not m:
        self._body = lambda: body
        return real_start(self)
    job_id = uuid.uuid4().hex
    mod._register_job(job_id, {"status": "downloading", "url": body["url"],
                               "error": None, "path": None})
    threading.Thread(target=fake_import, args=(job_id, m.group(1)), daemon=True).start()
    self._send(202, {"job_id": job_id, "status": "queued"})

mod._Handler._handle_download_start = test_download_start
mod.main()
EOF
  cd "$HERE/.."
  nohup uv run --no-project --with numpy --with soundfile --with librosa \
    --with pyrubberband python3 "$B/companion-test.py" "$PWD/companion/melodize-companion" \
    "$B/companion.json" > "$B/companion.log" 2>&1 &
  echo $! > "$PIDFILE"
  i=0; until curl -fs "http://127.0.0.1:$PORT/health" >/dev/null; do
    i=$((i+1)); [ $i -lt 120 ] || { tail -20 "$B/companion.log" >&2; exit 1; }
    running || { tail -20 "$B/companion.log" >&2; exit 1; }
    sleep 1
  done
  echo "companion on http://127.0.0.1:$PORT (key in $B/companion.key)"
  ;;
defines)
  host=localhost; [ "${2:-}" = android ] && host=10.0.2.2
  echo "--dart-define=COMPANION_URL=http://$host:$PORT --dart-define=COMPANION_KEY=$(key)"
  ;;
down)
  if running; then kill "$(cat "$PIDFILE")"; fi
  rm -f "$PIDFILE"
  ;;
*) echo "usage: $0 up|defines [android]|down" >&2; exit 2 ;;
esac
