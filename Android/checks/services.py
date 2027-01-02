"""Stand-ins for ElevenLabs and for a text service in OpenAI's format, with made-up answers. They say nothing about how good the real ones are, only
whether the app asks them in the right way and treats their answers as it should. The requests follow ElevenLabsProtocol.swift and VoiceEdit.swift."""
import base64, hashlib, http.server, json, re, struct, threading, time, urllib.parse

KEY = "made-up-key"
asked, problems = [], []            # What the app asked for, and what was wrong about it.
mode = {"live": "good"}             # "good" confirms the words, "broken" drops the connection, "silent" never confirms.
WHOLE = "Please call zintra today"  # What the whole recording says.
LIVE = ["Please call", "Please call zintra", "Please call zintra about the live words"]
EDITS = {"Devanagari": "कल मीटिंग है।", "natural English": "The meeting is tomorrow.", "never in Devanagari": "Kal meeting hai.", "Correct only": "The meetings are tomorrow.", "professional tone for work": "Kindly note that the meetings are tomorrow.",
         "relaxed chat message": "Heads up, meetings tomorrow!", "short, polite email": "Hello,\n\nPlease call zintra today.\n\nThank you.", "shorter": "Meeting tomorrow."}

def start(): threading.Thread(target=http.server.ThreadingHTTPServer(("", 8788), Server).serve_forever, daemon=True).start()
def count(kind): return sum(a[0] == kind for a in asked)

class Server(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def reply(self, body, status=200):
        data = json.dumps(body).encode()
        self.send_response(status); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
    def body(self):
        if "chunked" in self.headers.get("Transfer-Encoding", ""):
            data = b""
            while True:
                size = int(self.rfile.readline().split(b";")[0], 16); data += self.rfile.read(size); self.rfile.readline()
                if not size: return data
        return self.rfile.read(int(self.headers.get("Content-Length") or 0))
    def key(self):
        if self.headers.get("xi-api-key") == KEY: return True
        problems.append("key " + self.path); self.reply({"detail": {"status": "invalid_api_key"}}, 401)

    def do_GET(self):
        url = urllib.parse.urlsplit(self.path)
        if url.path == "/v1/speech-to-text/realtime": return self.key() and self.live(urllib.parse.parse_qs(url.query))
        if url.path == "/v1/models" and "xi-api-key" in self.headers:
            asked.append(("models", "ElevenLabs")); return self.reply([{"model_id": m} for m in ("scribe_v3", "scribe_v4_test", "scribe_v4_live", "eleven_voice")])
        if url.path == "/v1/models": asked.append(("models", "text")); return self.reply({"data": [{"id": "small-model"}, {"id": "test-model"}]})
        if url.path == "/v1/user": return self.key() and self.reply({"user_id": "x"})
        self.reply({}, 404)

    def do_POST(self):
        raw = self.body()
        if self.path == "/v1/speech-to-text":
            if not self.key(): return
            fields = dict(re.findall(rb'name="(\w+)"\r\n\r\n([^\r]*)', raw)); asked.append(("speech", fields.get(b"model_id", b"").decode(), len(raw)))
            if b"RIFF" not in raw or b"model_id" not in fields: problems.append("recording")
            return self.reply({"text": WHOLE, "words": []})
        if self.path == "/v1/chat/completions":
            request = json.loads(raw); system, user = (m["content"] for m in request["messages"])
            asked.append(("text", request["model"], system[:60], user))
            if "editing instruction" in system:
                wish = json.loads(user)["instruction"]; answer = next((text for sign, text in EDITS.items() if sign in wish and not (sign == "Devanagari" and "never in Devanagari" in wish)), "Changed.")
            else: answer = re.sub(r"(?s).*<transcript>\s*|\s*</transcript>.*", "", user).strip().capitalize() + "!"
            return self.reply({"choices": [{"finish_reason": "stop", "message": {"role": "assistant", "content": answer}}]})
        self.reply({}, 404)

    def live(self, q):
        want = {"audio_format": ["pcm_16000"], "commit_strategy": ["manual"]}
        if any(q.get(k) != v for k, v in want.items()) or not q.get("model_id"): problems.append("live address " + self.path)
        accept = base64.b64encode(hashlib.sha1((self.headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
        self.send_response(101); self.send_header("Upgrade", "websocket"); self.send_header("Connection", "Upgrade"); self.send_header("Sec-WebSocket-Accept", accept); self.end_headers()
        self.close_connection = True
        sound, shown, last = 0, 0, False
        def say(**event):
            data = json.dumps(event).encode(); self.wfile.write(bytes([0x81]) + (bytes([len(data)]) if len(data) < 126 else b"\x7e" + struct.pack(">H", len(data))) + data); self.wfile.flush()
        say(message_type="session_started", session_id="x")
        try:
            while True:
                head = self.rfile.read(2)
                if len(head) < 2 or head[0] & 15 == 8: break
                size = head[1] & 127
                if size == 126: size = struct.unpack(">H", self.rfile.read(2))[0]
                elif size == 127: size = struct.unpack(">Q", self.rfile.read(8))[0]
                mask, data = self.rfile.read(4), self.rfile.read(size)
                if head[0] & 15 != 1: continue
                event = json.loads(bytes(b ^ mask[i % 4] for i, b in enumerate(data)))
                if event.get("message_type") != "input_audio_chunk" or event.get("sample_rate") != 16000: problems.append("live message")
                sound += len(base64.b64decode(event["audio_base_64"]))
                if mode["live"] == "broken" and sound > 32000: break
                if sound > 24000 * (shown + 1) and shown < len(LIVE): say(message_type="partial_transcript", text=LIVE[shown]); shown += 1
                if event["commit"]:
                    last = True
                    if mode["live"] == "good": say(message_type="committed_transcript", text=LIVE[-1])
        except (OSError, ValueError): pass
        asked.append(("live", q["model_id"][0], sound, last))
    def log_message(self, *_): pass
