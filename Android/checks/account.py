"""A stand-in for the account server, with made-up data. It follows supabase/migrations and the sign-in of the real one, and its
items are sealed the way the iPhone and Windows apps seal them, written here a third time so that a mistake in the app shows."""
import base64, hashlib, hmac, http.server, json, re, secrets, threading, urllib.parse
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

OWNER, CODE = "11111111-2222-4333-8444-555555555555", "008J4-CT4AN-K7F24-SNAXW-SQFEZ-W"
SECRET = bytes(i * 17 for i in range(16))
rows, lock, pending, problems = {}, threading.Lock(), {}, []
token = {"now": "", "refresh": ""}
known = [False] # Whether the page sends people on without asking, as Google does for someone it knows.

def derive(purpose):
    root = hmac.new(b"FlowVoice sync v1", SECRET, hashlib.sha256).digest()
    return hmac.new(root, f"{purpose}:{OWNER}".encode() + b"\1", hashlib.sha256).digest()
def seal(name, **fields):
    nonce = secrets.token_bytes(12)
    return base64.b64encode(nonce + AESGCM(derive("items")).encrypt(nonce, json.dumps(fields).encode(), f"{OWNER}\n{name}".encode())).decode()
def unseal(name):
    raw = base64.b64decode(rows[name]["body"])
    return json.loads(AESGCM(derive("items")).decrypt(raw[:12], raw[12:], f"{OWNER}\n{name}".encode()))
def put(name, **fields):
    """An edit made on another device."""
    with lock: rows[name] = {"id": name, "body": seal(name, **fields), "deleted": False, "rev": top() + 1}
def top(): return max([r["rev"] for r in rows.values()], default=0)
def items(kind): return {name: unseal(name) for name, row in list(rows.items()) if name.startswith(kind + "/") and not row["deleted"]}

def start():
    put("vault/check", check="flowvoice")
    rows["vault/key"] = {"id": "vault/key", "body": CODE, "deleted": False, "rev": top() + 1}
    put("note/0b9a0000-0000-4000-8000-000000000001", text="Buy a new lamp for the office", raw="buy a new lamp for the office", title="Lamp from the iPhone", created="1767225600000", duration="2.5")
    put("meet/0b9a0000-0000-4000-8000-000000000002", text="Fee talk", created="1767225600000", detail=json.dumps({"title": "Fee talk from the iPhone", "summary": "The fee stays the same.", "takeaways": ["No change"], "language": "en-US", "duration": 30,
        "segments": [{"id": "0B9A0000-0000-4000-8000-000000000003", "speakerLabel": "Speaker 1", "text": "The fee stays the same this year.", "startTime": 0, "endTime": 4}], "actions": [{"id": "0B9A0000-0000-4000-8000-000000000004", "title": "Send the letter", "isCompleted": False, "sourceExcerpt": ""}], "highlights": []}))
    put("set/instructions", value="British spelling")
    threading.Thread(target=http.server.ThreadingHTTPServer(("", 8787), Server).serve_forever, daemon=True).start()

class Server(http.server.BaseHTTPRequestHandler):
    def reply(self, body, status=200, kind="application/json"):
        data = body.encode() if isinstance(body, str) else json.dumps(body).encode()
        self.send_response(status); self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
    def body(self):
        if "chunked" in self.headers.get("Transfer-Encoding", ""):
            data = b""
            while True:
                size = int(self.rfile.readline().split(b";")[0], 16); data += self.rfile.read(size); self.rfile.readline()
                if not size: return data
        return self.rfile.read(int(self.headers.get("Content-Length") or 0))
    def allowed(self):
        ok = self.headers.get("apikey", "").startswith("sb_publishable_") and self.headers.get("Authorization") == "Bearer " + token["now"]
        if not ok: self.reply({"message": "no"}, 401)
        return ok
    def session(self):
        token["now"], token["refresh"] = secrets.token_hex(8), secrets.token_hex(8)
        # Ends within a minute and a half, so the app has to renew it before every request.
        return {"access_token": token["now"], "refresh_token": token["refresh"], "expires_in": 80, "user": {"id": OWNER, "email": "test@example.com", "user_metadata": {"full_name": "Test Person", "picture": 5}}}
    def do_GET(self):
        url = urllib.parse.urlsplit(self.path); q = dict(urllib.parse.parse_qsl(url.query))
        if url.path == "/auth/v1/authorize":
            if q.get("provider") != "google" or q.get("redirect_to") != "flowvoice://auth/callback" or q.get("code_challenge_method") != "s256": problems.append("sign-in address " + self.path)
            code = secrets.token_hex(8); pending[code] = q.get("code_challenge")
            if known[0]: self.send_response(302); self.send_header("Location", f"flowvoice://auth/callback?code={code}"); self.end_headers(); return
            return self.reply(f"<!doctype html><meta name=viewport content='width=device-width'><body style='font:24px sans-serif'><p>A made-up sign-in page</p><a href='flowvoice://auth/callback?code={code}'>Continue as Test Person</a>", kind="text/html")
        if url.path != "/rest/v1/flowvoice_items": return self.reply({}, 404)
        if not self.allowed(): return
        with lock: found = sorted((r for r in rows.values() if ("id" not in q or r["id"] == q["id"][3:]) and ("rev" not in q or r["rev"] > int(q["rev"][3:]))), key=lambda r: r["rev"])
        self.reply(found[:int(q.get("limit", 1000))])
    def do_POST(self):
        url = urllib.parse.urlsplit(self.path); raw = self.body(); data = json.loads(raw or b"{}")
        if url.path == "/auth/v1/token":
            if "pkce" in url.query:
                want = base64.urlsafe_b64encode(hashlib.sha256(data["code_verifier"].encode()).digest()).decode().rstrip("=")
                if pending.pop(data["auth_code"], None) != want: problems.append("the proof did not match"); return self.reply({}, 400)
            elif data.get("refresh_token") != token["refresh"]: return self.reply({}, 400)
            return self.reply(self.session())
        if url.path == "/auth/v1/logout": return self.reply("", 204)
        if url.path != "/rest/v1/rpc/flowvoice_push": return self.reply({}, 404)
        if not self.allowed(): return
        saved = []
        with lock:
            for item in data["items"]:
                if not re.match(r"^[a-z]{2,10}/[A-Za-z0-9_-]{1,80}$", item["id"]) or len(data["items"]) > 200: problems.append("item " + item["id"])
                old = rows.get(item["id"], {"rev": 0})["rev"]
                if old == item["base"]: rows[item["id"]] = {"id": item["id"], "body": item["body"], "deleted": item["deleted"], "rev": top() + 1}
                saved.append({"id": item["id"], "rev": rows[item["id"]]["rev"] if old == item["base"] else None})
        self.reply(saved)
    def log_message(self, *_): pass
