# Sulehri local server:
#   POST /            {"text": "...", "voice": "af_heart", "speed": 0.85} -> WAV audio
#                     ElevenLabs first (key ELEVEN_LABS in ~/Sulehri/.env), Kokoro on this Mac as backup.
#                     Header X-Engine says which one made it.
#   GET  /search?q=   -> quick web results (Google + Wikipedia in parallel, ~1-2.5 s)
import io, json, os, re, sys, threading, time, urllib.error, urllib.parse, urllib.request
from concurrent.futures import ThreadPoolExecutor, wait

import wave
import soundfile as sf
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from kokoro_onnx import Kokoro

PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 51723
models = sys.argv[1]
# The int8 model is ~2x faster on an M1 CPU than the full one, so the voice stays ahead of the lesson.
# On Intel it's the other way round: the full model is ~3x faster (2.3 s vs 7.7 s per sentence on an i9).
import platform
import onnxruntime as rt
_intel = platform.machine() == "x86_64"
_order = ["kokoro-v1.0.onnx", "kokoro-v1.0.int8.onnx"] if _intel else ["kokoro-v1.0.int8.onnx", "kokoro-v1.0.onnx"]
_model = next((p for p in (os.path.join(models, n) for n in _order) if os.path.exists(p)), os.path.join(models, _order[-1]))
_opts = rt.SessionOptions()
_opts.intra_op_num_threads = max(4, (os.cpu_count() or 8) // 2) if _intel else 4   # physical cores on Intel; the 4 fast cores on M1
kokoro = Kokoro.from_session(rt.InferenceSession(_model, sess_options=_opts, providers=["CPUExecutionProvider"]),
                             os.path.join(models, "voices-v1.0.bin"))
lock = threading.Lock()
cond = threading.Condition()
urgent_waiting = 0


# --- ElevenLabs (main voice) ---
def _load_key():
    for k in ("ELEVEN_LABS", "ELEVENLABS_API_KEY"):
        if os.environ.get(k):
            return os.environ[k].strip()
    for f in (os.path.expanduser("~/Library/Application Support/Sulehri/.env"), os.path.expanduser("~/Sulehri/.env")):
        try:
            for line in open(f):
                k, _, v = line.strip().partition("=")
                if k.strip() in ("ELEVEN_LABS", "ELEVENLABS_API_KEY") and v.strip():
                    return v.strip().strip('"\'')
        except OSError:
            pass
    return ""


EL_KEY = _load_key()
EL_MODEL = "eleven_flash_v2_5"   # fastest, and half the credits per character
# The app sends "el_voice". If it is missing, the Kokoro name maps to the closest ElevenLabs voice.
EL_VOICES = {
    "af_heart": "EXAVITQu4vr4xnSDxMaL",   # Sarah - warm, reassuring
    "af_bella": "hpp4J3VqNfWAUOO0d1Us",   # Bella - bright
    "af_nicole": "XrExE9yKIg1WjnnlVkGX",  # Matilda - calm, professional
    "bf_emma": "Xb7hH8MSUJpSbSDYk0k2",    # Alice - British educator
    "am_michael": "iP95p4xoKVk53GoZ742B", # Chris - friendly
    "am_fenrir": "nPczCjzI2devNBz1zQrb",  # Brian - deep
    "am_puck": "TX3LPaxmHKxFdv7VOQHJ",    # Liam - energetic
    "bm_george": "JBFqnCBsd6RMkjVDRZzb",  # George - British
}
el_slots = threading.Semaphore(2)   # the free plan allows only a few requests at the same time
el_off_until = 0.0   # after a failure, skip ElevenLabs for a while so the voice doesn't stall


def el_on():
    return bool(EL_KEY) and time.time() >= el_off_until


def eleven(text, voice, speed, el_voice=""):
    global el_off_until
    url = "https://api.elevenlabs.io/v1/text-to-speech/%s?output_format=pcm_24000" % (el_voice if re.fullmatch(r"[A-Za-z0-9]{10,40}", el_voice) else EL_VOICES.get(voice, EL_VOICES["af_heart"]))
    body = json.dumps({"text": text, "model_id": EL_MODEL,
                       "voice_settings": {"speed": max(0.7, min(1.2, speed))}}).encode()
    req = urllib.request.Request(url, data=body, method="POST",
                                 headers={"xi-api-key": EL_KEY, "Content-Type": "application/json"})
    try:
        with el_slots:
            for attempt in range(3):
                try:
                    with urllib.request.urlopen(req, timeout=6) as r:
                        pcm = r.read()
                    break
                except urllib.error.HTTPError as e:
                    if e.code != 429 or attempt == 2:
                        raise
                    time.sleep(0.8 * (attempt + 1))   # busy: wait a moment and try again
    except urllib.error.HTTPError as e:
        # 401/402/429 = bad key, out of credits or rate limited: use Kokoro for a good while.
        el_off_until = time.time() + (1800 if e.code in (401, 402) else 60 if e.code == 429 else 20)
        print("ElevenLabs HTTP %d, using Kokoro" % e.code, file=sys.stderr, flush=True)
        return None
    except Exception as e:
        el_off_until = time.time() + 20
        print("ElevenLabs failed (%s), using Kokoro" % e, file=sys.stderr, flush=True)
        return None
    if len(pcm) < 100:
        return None
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(24000); w.writeframes(pcm)
    return buf.getvalue()


def speak(text, voice, speed, urgent=True, el_voice=""):
    """Returns (wav bytes, engine name)."""
    if el_on():
        d = eleven(text, voice, speed, el_voice)
        if d:
            return d, "elevenlabs"
    return synth(text, voice, speed, urgent), "kokoro"


def synth(text, voice, speed, urgent=True):
    """Kokoro. Lesson sentences (urgent) always go before background work like warming up the short phrases."""
    global urgent_waiting
    with cond:
        if urgent:
            urgent_waiting += 1
        else:
            cond.wait_for(lambda: urgent_waiting == 0)
    try:
        with lock:
            samples, rate = kokoro.create(text, voice=voice, speed=speed, lang="en-us")
    finally:
        if urgent:
            with cond:
                urgent_waiting -= 1
                cond.notify_all()
    buf = io.BytesIO()
    sf.write(buf, samples, rate, format="WAV", subtype="PCM_16")
    return buf.getvalue()


pool = ThreadPoolExecutor(max_workers=6)
FILLER = re.compile(r"^(hey |hi |okay |ok |so |please |sulehri,? )*(can you |could you |please )*(tell me |explain( to me)?|teach me|show me|what('s| is| are)|how (does|do|is|are)|why (does|do|is|are)|what does)\s+", re.I)


DROP = re.compile(r"\b(means?|meaning( of)?|exactly|actually|really|please|basically|to me|for me|in simple words|simply)\b", re.I)


def clean_query(q):
    # Keep the first clause ("explain what HEAD means in git, I am confused about it" -> "HEAD in git").
    q = re.split(r"[,.;!?]| i am | i'm | because ", q.strip(), maxsplit=1, flags=re.I)[0]
    for _ in range(4):  # "explain what ..." -> strip each lead-in word in turn
        q = FILLER.sub("", q.strip()).strip(" ?.!")
        q = re.sub(r"^(what|how|why|which|who|where|when)\s+", "", q, flags=re.I)
    q = DROP.sub(" ", q)
    q = re.sub(r"^(a|an|the) ", "", q.strip(), flags=re.I)
    return re.sub(r"\s+", " ", q).strip()


def get_json(url):
    req = urllib.request.Request(url, headers={"User-Agent": "Sulehri-tutor/1.0 (local study app)"})
    with urllib.request.urlopen(req, timeout=3) as r:
        return json.load(r)


def wiki(q):
    data = get_json("https://en.wikipedia.org/w/api.php?" + urllib.parse.urlencode({
        "action": "query", "generator": "search", "gsrsearch": q, "gsrlimit": 3, "prop": "extracts|info",
        "inprop": "url", "exintro": 1, "explaintext": 1, "exsentences": 5, "format": "json"}))
    pages = sorted(data.get("query", {}).get("pages", {}).values(), key=lambda p: p.get("index", 9))
    return [{"title": p["title"] + " (Wikipedia)", "url": p.get("fullurl", ""), "text": p.get("extract", "")[:700]} for p in pages]


def web(q):
    from ddgs import DDGS
    out = []
    for backend in ("google", "duckduckgo"):
        try:
            for r in DDGS().text(q, max_results=5, backend=backend):
                out.append({"title": r.get("title", ""), "url": r.get("href", ""), "text": r.get("body", "")[:400]})
            if out:
                break
        except Exception:
            pass
    return out


def search(q, deadline=3.0):
    q = clean_query(q)
    futures = [pool.submit(web, q), pool.submit(wiki, q)]
    done, _ = wait(futures, timeout=deadline)
    results = []
    for f in futures:  # Google first, then Wikipedia
        if f in done and not f.exception():
            results += f.result()
    return {"query": q, "results": results[:7]}


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        u = urllib.parse.urlparse(self.path)
        if u.path == "/search":
            q = urllib.parse.parse_qs(u.query).get("q", [""])[0]
            body = json.dumps(search(q)).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"elevenlabs" if el_on() else b"kokoro")

    def do_POST(self):
        try:
            req = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            data, engine = speak(req["text"], req.get("voice", "af_heart"), float(req.get("speed", 0.85)), bool(req.get("urgent", True)), str(req.get("el_voice", "")))
            self.send_response(200)
            self.send_header("Content-Type", "audio/wav")
            self.send_header("X-Engine", engine)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        except Exception as e:
            self.send_response(500)
            self.end_headers()
            self.wfile.write(str(e).encode())

    def log_message(self, *a):
        pass


def watch_parent():
    # Quit when the Sulehri app quits.
    parent = os.getppid()
    while True:
        time.sleep(2)
        if os.getppid() != parent:
            os._exit(0)


synth("Hello.", "af_heart", 1.0)  # warm up
threading.Thread(target=watch_parent, daemon=True).start()
print("READY " + ("elevenlabs" if el_on() else "kokoro"), flush=True)
ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
