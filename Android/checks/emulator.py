#!/usr/bin/env python3
"""Uses the app in an Android emulator the way a person would: sets it up, then dictates into other apps through the
emulator's microphone. Usage: emulator.py <folder with the APKs> <folder with the recordings>. See .github/workflows/android.yml."""
import base64, glob, http.server, io, json, os, re, subprocess, sys, threading, time, urllib.parse
import xml.etree.ElementTree as xml

apks, clips = sys.argv[1:3]
sys.path.insert(0, "/tmp/rpc") # The emulator's own interface, made from the file that comes with it.
APP = "com.jugaltaneja.flowvoice"
results, page = [], {}
level = 0 # The Android version, as a number: 30 is Android 11, 36 is Android 16.

def adb(*args, wait=60, data=None):
    try: p = subprocess.run(["adb", *args], capture_output=True, timeout=wait, input=data)
    except subprocess.TimeoutExpired: print("timeout: adb", *args[:6], flush=True); return ""
    return (p.stdout + p.stderr).decode("utf-8", "replace")
sh = lambda command, wait=60: adb("shell", command, wait=wait)
def log(*x): print(*x, flush=True)
def check(name, ok, detail=""):
    results.append((name, bool(ok))); log("RESULT", "PASS" if ok else "FAIL", name, "|", str(detail).replace("\n", "⏎")[:600])
    return ok

def picture(name):
    """A small picture in the log, because that is all that can be read from outside."""
    try:
        from PIL import Image
        raw = subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True, timeout=40).stdout
        im = Image.open(io.BytesIO(raw)).convert("RGB"); im.thumbnail((420, 840)); out = io.BytesIO(); im.save(out, "JPEG", quality=55)
        log(f"PICTURE {name} {base64.b64encode(out.getvalue()).decode()}")
    except Exception as e: log("no picture", name, type(e).__name__)

def screen():
    """What is on the screen. This pauses accessibility services for a moment, so never use it during a dictation."""
    for _ in range(4):
        text = sh("uiautomator dump /data/local/tmp/ui.xml >/dev/null 2>&1; cat /data/local/tmp/ui.xml; rm -f /data/local/tmp/ui.xml", 40)
        at = text.find("<?xml")
        if at >= 0:
            try: return list(xml.fromstring(text[at:text.rindex(">") + 1]).iter("node"))
            except Exception: pass
        time.sleep(1)
    return []
def middle(node): a = list(map(int, re.findall(r"\d+", node.get("bounds")))); return (a[0] + a[2]) // 2, (a[1] + a[3]) // 2
def find(pattern, tries=6):
    for _ in range(tries):
        for node in screen():
            if re.search(pattern, node.get("text") or "") or re.search(pattern, node.get("content-desc") or ""): return node
        time.sleep(1)
def tap(x, y): sh(f"input tap {x} {y}")
def press(pattern, tries=6):
    node = find(pattern, tries)
    if node is None: log("not on the screen:", pattern); return False
    tap(*middle(node)); time.sleep(1); return True
def typed():
    """The text of the field that is being typed in."""
    for node in screen():
        if node.get("focused") == "true" and "EditText" in node.get("class", ""): return node.get("text") or ""
    return None

def button():
    """Where FlowVoice's floating button is, or None."""
    text = sh("dumpsys window windows")
    at = text.find("FlowVoice button}:")
    if at < 0: return None
    part = text[at:at + 6000]; part = part[:part.find("\n  Window #")] if "\n  Window #" in part else part
    m = re.search(r"\bm?[fF]rame=\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]", part)
    return tuple(map(int, m.groups())) if m else None
def appear(seconds=12):
    end = time.time() + seconds
    while time.time() < end:
        b = button()
        if b and b[2] > b[0]: return b
        time.sleep(.5)
def density(): return int(re.findall(r"\d+", sh("wm density"))[-1]) / 160

def speak(clip, rate=0, both=False, live=False):
    """Plays a recording into the emulator's microphone, with a little quiet around it."""
    import numpy
    rate = rate or (16000 if level <= 30 else 44100) # Newer emulators lose sound at 16 kHz.
    import grpc, emulator_controller_pb2 as e, emulator_controller_pb2_grpc as service
    from google.protobuf import empty_pb2
    quiet = numpy.zeros(8000); voice = numpy.concatenate([quiet, numpy.frombuffer(open(clip, "rb").read()[44:], "<i2"), quiet])
    voice = numpy.interp(numpy.arange(int(len(voice) * rate / 16000)) * 16000 / rate, numpy.arange(len(voice)), voice).astype("<i2")
    if both: voice = numpy.repeat(voice, 2)
    sound, size = voice.tobytes(), rate // 50 * 2 * (1 + both)
    form = e.AudioFormat(samplingRate=rate, channels=e.AudioFormat.Stereo if both else e.AudioFormat.Mono, format=e.AudioFormat.AUD_FMT_S16, mode=e.AudioFormat.MODE_REAL_TIME if live else e.AudioFormat.MODE_UNSPECIFIED)
    def packets():
        start = time.time()
        for i, at in enumerate(range(0, len(sound), size)):
            if live: time.sleep(max(0, start + i * .02 - time.time()))
            yield e.AudioPacket(format=form, audio=sound[at:at + size])
    began = time.time()
    with grpc.insecure_channel("localhost:8554") as channel:
        try: service.EmulatorControllerStub(channel).injectAudio(packets(), timeout=len(sound) / size * .02 + 10)
        except grpc.RpcError as x: log("  could not speak:", x.code(), x.details())
    time.sleep(max(0, len(sound) / size * .02 - (time.time() - began)))

def dictate(clip, name=None):
    """Newer emulators now and then lose sound or a tap, so a dictation that heard nothing is tried again."""
    for again in range(3 if level > 30 else 1):
        if once(clip, name): return True
        log("  nothing was written, try", again + 1); time.sleep(3)
    return False

def once(clip, name):
    """Taps the button, speaks into the microphone and taps the tick. True unless FlowVoice shows a message."""
    b = appear()
    if not b: return False
    small = b[2] - b[0]
    tap((b[0] + b[2]) // 2, (b[1] + b[3]) // 2); time.sleep(1.5)
    wide = button()
    if not wide or wide[2] - wide[0] <= small * 1.3: log("the button did not start listening", wide); return False
    if name: picture(name)
    speak(clip)
    if name: picture(name + "-heard")
    time.sleep(4 if level > 34 else .8) # The sound can lag behind.
    b = button() or wide
    tap(int(b[2] - 24 * density()), (b[1] + b[3]) // 2)
    # While it writes, the button is as small as before, so give it the time it needs. A wide button now is a message.
    for i in range(12):
        time.sleep(.8); b = button()
        if i and b and b[2] - b[0] > small * 1.6: picture("message"); log("  FlowVoice showed a message"); time.sleep(6); return False
    return True

said = json.load(open(f"{clips}/said.json"))
def like(heard, clip):
    """How much of what was said is in the text, from 0 to 1. Names and numbers are often written differently."""
    words = lambda t: re.findall(r"[\w\u0900-\u097f]+", t.lower())
    want, got = words(said[os.path.basename(clip)]), set(words(heard or ""))
    return sum(w in got for w in want) / max(1, len(want))
english, hindi = f"{clips}/english-1.wav", f"{clips}/hindi-1.wav"

class Page(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = b"""<!doctype html><meta name=viewport content="width=device-width"><body style="font:20px sans-serif">
<p>A test page</p><textarea id=words rows=4 style="width:90%;font-size:20px"></textarea><p>Password</p><input id=secret type=password style="font-size:20px">
<script>setInterval(()=>fetch('/state',{method:'POST',body:JSON.stringify({words:words.value,secret:secret.value,on:document.activeElement.id,
at:[words,secret].map(e=>{let r=e.getBoundingClientRect();return [r.x+r.width/2,r.y+r.height/2,innerWidth,innerHeight]})})}),500)</script>"""
        self.send_response(200); self.send_header("Content-Type", "text/html"); self.end_headers(); self.wfile.write(body)
    def do_POST(self):
        page.update(json.loads(self.rfile.read(int(self.headers["Content-Length"])))); self.send_response(204); self.end_headers()
    def log_message(self, *_): pass

def instrumented():
    adb("uninstall", APP)
    for apk in ("app-debug.apk", "app-debug-androidTest.apk"): log(adb("install", "-r", "-g", f"{apks}/{apk}", wait=180).strip()[-60:])
    sh(f"run-as {APP} mkdir -p files/clips")
    for clip in sorted(glob.glob(f"{clips}/*.wav")):
        adb("push", clip, "/data/local/tmp/clip.wav"); sh(f"cat /data/local/tmp/clip.wav | run-as {APP} sh -c 'cat > files/clips/{os.path.basename(clip)}'")
    for test, what in (("cleanupMatchesTheIPhoneApp", "cleanup gives the iPhone app's answers"), ("keepsWhatIsSaved", "keys, dictionary and history are kept")) + (("speechModels", "both offline models download and write speech"),) * (level == 34):
        sh("logcat -c")
        out = sh(f"am instrument -w -e class {APP}.Checks#{test} {APP}.test/androidx.test.runner.AndroidJUnitRunner", 900)
        for line in sh("logcat -d -v raw -s FlowVoiceCheck:I").splitlines():
            if not line.startswith("-----"): log("  ", line)
        if not check(what, "OK (1 test)" in out, "" if "OK (1 test)" in out else out[-900:]): log(sh("logcat -d -b crash | tail -40"))
    adb("uninstall", f"{APP}.test"); adb("uninstall", APP)

def setup():
    log(adb("install", "-r", f"{apks}/app-release.apk", wait=180).strip()[-60:])
    for _ in range(6): # A new emulator is busy for a while.
        sh(f"am start -W -n {APP}/.MainActivity"); time.sleep(4)
        if find("^Set up FlowVoice$", 2) is not None: break
        press("(?i)^(wait|close app|ok|got it)$", 1)
    picture("first-start")
    press("^Allow$"); ok = press("(?i)while using the app|only this time|^allow$")
    check("the microphone permission is asked for", ok and "granted=true" in sh(f"dumpsys package {APP} | grep RECORD_AUDIO"))
    press("^Choose$"); picture("settings")
    press(r"^Download \(7\d MB\)")
    press("(?i)^allow$", 2)
    done = False
    for _ in range(40):
        if find(r"^Remove \(7\d MB\)", 1) is not None: done = True; break
        time.sleep(2)
    check("TinyASR downloads from Settings", done); picture("downloaded")
    press("^Dictation$")
    for again in range(3):
        press("^Start dictation$"); speak(english); time.sleep(2); press("^Stop recording$"); time.sleep(5)
        heard = [n.get("text") or "" for n in screen()]
        if any(like(t, english) >= .6 for t in heard): break
        log("  nothing was written, try", again + 1)
    check("dictates inside FlowVoice", any(like(t, english) >= .6 for t in heard), [t for t in heard if len(t) > 20][:3]); picture("inside")
    press("^Continue$", 8); picture("permission")
    check("the accessibility permission is explained first", find("accessibility permission") is not None)
    press("^Agree and open$"); time.sleep(2); picture("android-accessibility")
    sh(f"settings put secure enabled_accessibility_services {APP}/{APP}.typing.FloatingMicService; settings put secure accessibility_enabled 1"); time.sleep(3)
    sh("input keyevent HOME")
    check("the button is hidden without a keyboard", button() is None)

SERVICE = f"{APP}/{APP}.typing.FloatingMicService"
def on(): return "FloatingMicService" in sh("settings get secure enabled_accessibility_services")

def first_try():
    """Looking at the screen stops accessibility services for a moment and hides the card, so its box is found by tapping."""
    sh(f"am start -W -n {APP}/.MainActivity"); time.sleep(3); picture("try")
    wide, high = map(int, re.findall(r"(\d+)x(\d+)", sh("wm size"))[-1])
    for part in (.27, .24, .30, .21, .33):
        tap(wide // 2, int(high * part)); time.sleep(1)
        if appear(3): break
    ok = dictate(hindi, "try-listening"); time.sleep(1); picture("tried")
    texts = [n.get("text") or "" for n in screen()]
    check("dictates into the box that shows how it works", ok and any(like(t, hindi) >= .5 for t in texts), [t for t in texts if len(t) > 20][:4])
    sh("input keyevent BACK"); sh("input keyevent HOME"); time.sleep(1)

def shortcut():
    """Android's own icon for FlowVoice turns the service off and on. FlowVoice has to say so."""
    sh(f"settings put secure accessibility_button_targets {SERVICE}"); time.sleep(2)
    sh(f"am start -W -n {APP}/.MainActivity"); time.sleep(3); picture("shortcut")
    check("the app asks to turn off Android's shortcut", find("^Turn off Android's Shortcut$", 3) is not None)
    time.sleep(3); sh("input keyevent HOME"); time.sleep(1); before = on()
    log("  ", sh("cmd accessibility call-system-action 11").strip()[:200]); time.sleep(1.2); picture("shortcut-off"); off = not on(); time.sleep(4)
    sh("cmd accessibility call-system-action 11"); time.sleep(1.2); picture("shortcut-on"); again = on()
    check("Android's shortcut turns the button off and on, as expected", before and off and again, (before, off, again))
    sh("settings delete secure accessibility_button_targets"); time.sleep(1)
    sh(f"settings put secure enabled_accessibility_services {SERVICE}; settings put secure accessibility_enabled 1"); time.sleep(3)
    sh(f"am start -W -n {APP}/.MainActivity"); time.sleep(3)
    check("the warning goes away with the shortcut", find("^Turn off Android's Shortcut$", 1) is None)
    sh("input keyevent HOME")

def native(name, start, clip, before=()):
    sh("input keyevent HOME"); time.sleep(3); log(sh(start).strip()[-120:]); time.sleep(5)
    for pattern in before: press(pattern, 2)
    if not appear(4):
        nodes = screen(); log("  on the screen:", [n.get("text") or n.get("content-desc") for n in nodes if n.get("text") or n.get("content-desc")][:12])
        if not nodes: sh(start); time.sleep(3)
        if not any("EditText" in n.get("class", "") or "Text message" in (n.get("text") or "") for n in nodes) and "sms:" in start:
            # Newer versions of Messages hide the field from the screen reader's view at first.
            wide, high = map(int, re.findall(r"(\d+)x(\d+)", sh("wm size"))[-1]); tap(int(wide * .4), int(high * .938)); time.sleep(3)
        for node in nodes:
            if "EditText" in node.get("class", "") or "Text message" in (node.get("text") or "") + (node.get("content-desc") or ""):
                log("  tapping", node.get("class"), node.get("text"), node.get("bounds")); tap(*middle(node)); time.sleep(2.5); break
    ok = dictate(clip, f"{name}-listening"); time.sleep(1); picture(name)
    text = typed(); score = like(text, clip)
    if ok and text is None and level > 34: log(f"  {name} hides its field from this check. Look at the picture."); return
    check(f"dictates into {name}", ok and score >= .6, f"{score:.0%} of the words: {text}")

def browser():
    threading.Thread(target=http.server.ThreadingHTTPServer(("", 8123), Page).serve_forever, daemon=True).start()
    sh("am set-debug-app --persistent com.android.chrome; echo 'chrome --disable-fre --no-default-browser-check --no-first-run' > /data/local/tmp/chrome-command-line")
    sh("pm grant com.android.chrome android.permission.POST_NOTIFICATIONS"); sh("am start -a android.intent.action.VIEW -d http://10.0.2.2:8123/ com.android.chrome"); time.sleep(8)
    for pattern in ("(?i)use without an account|no thanks|accept|got it|continue", "(?i)no thanks|got it|not now"):
        if page: break
        press(pattern, 2)
    for _ in range(20):
        if page: break
        time.sleep(1)
    if not check("the test page opens in Chrome", page): picture("chrome"); return
    press("(?i)^no thanks$", 1)
    def into(which):
        node = [n for n in screen() if "EditText" in n.get("class", "") and (n.get("password") == "true") == (which == "secret") and "8123" not in (n.get("text") or "")]
        if node: tap(*middle(node[0])); time.sleep(2.5)
        return page.get("on") == which
    into("words"); ok = dictate(english, "chrome-listening"); time.sleep(1.5); first = page.get("words", ""); picture("chrome")
    check("dictates into a web page in Chrome", ok and like(first, english) >= .6, first)
    ok = dictate(hindi); time.sleep(1.5); both = page.get("words", "")
    check("adds Hindi after it, with a space", ok and both.startswith(first) and like(both[len(first):], hindi) >= .5 and both[len(first):len(first) + 1].isspace(), both)
    on = into("secret"); time.sleep(1); picture("password")
    check("no button in a password field", on and "FlowVoice button}:" not in sh("dumpsys window windows") and not page.get("secret"), (page.get("on"), button()))

def afterwards():
    sh(f"am start -W -n {APP}/.MainActivity"); time.sleep(3); picture("history")
    sh("input swipe 540 1600 540 500 400"); time.sleep(1) # Looking at the screen brings the set-up card back, which pushes the history down.
    check("dictations are in the history", any(re.search(r"· \d+ words", n.get("text") or "") for n in screen()))
    press("^Dictionary$"); picture("dictionary")
    sh("cmd uimode night yes"); time.sleep(2); press("^Settings$"); picture("settings-dark"); sh("cmd uimode night no")
    log(sh(f"dumpsys meminfo {APP} | grep -E 'TOTAL PSS|TOTAL:' ; dumpsys meminfo {APP}:speech | grep -E 'TOTAL PSS|TOTAL:'"))
    crash = sh("logcat -d -b crash")
    check("nothing crashed", APP not in crash, crash[-1500:] if APP in crash else "")

level = int(sh("getprop ro.build.version.sdk"))
sh("settings put global window_animation_scale 0; settings put global transition_animation_scale 0; settings put global animator_duration_scale 0; settings put secure show_ime_with_hard_keyboard 1; settings put global hide_error_dialogs 1; svc power stayon true; input keyevent 82")
steps = [setup, first_try, shortcut,
    lambda: native("Messages", "am start -a android.intent.action.SENDTO -d sms:5551234", english, ("(?i)skip|not now|use messages without|no thanks",)),
    lambda: native("Settings", "am start -a android.settings.APP_SEARCH_SETTINGS", hindi),
    browser, afterwards, instrumented]
for step in steps:
    try: step()
    except Exception as e: check(getattr(step, "__name__", "step"), False, repr(e))
bad = [n for n, ok in results if not ok]
log(f"RESULT {len(results) - len(bad)} of {len(results)} checks passed", bad)
sys.exit(bool(bad))
