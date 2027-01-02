#!/usr/bin/env python3
"""Uses the app in an Android emulator the way a person would: sets it up, then dictates into other apps through the
emulator's microphone. Usage: emulator.py <folder with the APKs> <folder with the recordings> <dictation, languages, account, meeting, features or editing>. See .github/workflows/android.yml."""
import base64, glob, http.server, io, json, os, re, subprocess, sys, threading, time, urllib.parse
import xml.etree.ElementTree as xml

apks, clips, part = sys.argv[1:4]
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); import account, backup, services
sys.path.insert(0, "/tmp/rpc") # The emulator's own interface, made from the file that comes with it.
APP = "com.jugaltaneja.flowvoice"
results, page, orders = [], {}, []
level = 0 # The Android version, as a number: 30 is Android 11, 36 is Android 16.

def adb(*args, wait=60, data=None):
    try: p = subprocess.run(["adb", *args], capture_output=True, timeout=wait, input=data)
    except subprocess.TimeoutExpired: print("timeout: adb", *args[:6], flush=True); return ""
    return (p.stdout + p.stderr).decode("utf-8", "replace")
sh = lambda command, wait=60: adb("shell", command, wait=wait)
def log(*x): print(*x, flush=True)
def check(name, ok, detail=""):
    results.append((name, bool(ok))); log("RESULT", "PASS" if ok else "FAIL", name, "|", str(detail).replace("\n", "⏎")[:900])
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
def touch(x, y):
    """A finger on the emulator's own screen. Android 11's file window ignores the taps of `input`, which do not say what made them."""
    import grpc, emulator_controller_pb2 as e, emulator_controller_pb2_grpc as service
    with grpc.insecure_channel("localhost:8554") as channel:
        for force in (1, 0): service.EmulatorControllerStub(channel).sendTouch(e.TouchEvent(touches=[e.Touch(x=x, y=y, identifier=0, pressure=force)]), timeout=10); time.sleep(.08)
def keyboard(): return re.search("mInputShown=true|mIsInputViewShown=true", sh("dumpsys input_method")) is not None
def press(pattern, tries=6):
    node = find(pattern, tries)
    if node is None: log("not on the screen:", pattern); return False
    tap(*middle(node)); time.sleep(1); return True
def scroll(up=False, far=1000): sh(f"input swipe 540 {600 if up else 600 + far} 540 {600 + far if up else 600} 300"); time.sleep(.8)
def reach(pattern, pages=12):
    """Scrolls down until it is on the screen."""
    for i in range(pages):
        node = find(pattern, 1)
        if node is not None: return node
        scroll()
def back():
    """The page's own arrow, or Android's when that has scrolled away. Android's closes an open keyboard first."""
    if not press("^Back$", 1): sh("input keyevent BACK"); time.sleep(1)
def words(): return [t for n in screen() for t in (n.get("text"), n.get("content-desc")) if t]
def opened(tab):
    sh(f"cmd statusbar collapse; am start -W -n {APP}/.MainActivity"); time.sleep(1.5)
    # Settings has headings with the same names as the tabs, so the lowest one on the screen is meant.
    for _ in range(6):
        found = [middle(n) for n in screen() if tab in (n.get("text"), n.get("content-desc"))]
        if found: tap(*max(found, key=lambda at: at[1])); time.sleep(1); return True
        time.sleep(1)
        if any(n.get("package") == APP for n in screen()) and keyboard(): sh("input keyevent BACK"); time.sleep(1) # It covers the tabs.
    log("no such tab:", tab); return False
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
    for again in range(3 if level > 30 else 2):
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
    words = lambda t: re.findall(r"[\w\u0900-\u097f\u0a80-\u0aff]+", t.lower())
    want, got = words(said[os.path.basename(clip)]), set(words(heard or ""))
    return sum(w in got for w in want) / max(1, len(want))
english, hindi = f"{clips}/english-1.wav", f"{clips}/hindi-1.wav"

class Page(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = b"""<!doctype html><meta name=viewport content="width=device-width"><body style="font:20px sans-serif">
<p>A test page</p><textarea id=words rows=4 style="width:90%;font-size:20px"></textarea><p>Password</p><input id=secret type=password style="font-size:20px">
<script>setInterval(()=>fetch('/state',{method:'POST',body:JSON.stringify({words:words.value,secret:secret.value,on:document.activeElement.id,
at:[words,secret].map(e=>{let r=e.getBoundingClientRect();return [r.x+r.width/2,r.y+r.height/2,innerWidth,innerHeight]})})}).then(r=>r.text()).then(t=>t&&eval(t)),500)</script>"""
        self.send_response(200); self.send_header("Content-Type", "text/html"); self.end_headers(); self.wfile.write(body)
    def do_POST(self):
        page.update(json.loads(self.rfile.read(int(self.headers["Content-Length"])))); order = (orders.pop(0) if orders else "").encode()
        self.send_response(200); self.send_header("Content-Length", str(len(order))); self.end_headers(); self.wfile.write(order)
    def log_message(self, *_): pass

def through_the_iphone():
    """Opens the backup Android wrote, lets the iPhone app's own types read and write it (Android/Cases), and puts that one on the phone."""
    passphrase = "tëst पासफ्रेज़ 12"
    try:
        sealed = subprocess.run(["adb", "exec-out", f"run-as {APP} cat files/android.fvbackup"], capture_output=True, timeout=60).stdout
        plain = backup.open_(sealed, passphrase); os.chmod(f"{apks}/swift/cases", 0o755)
        p = subprocess.run([f"{apks}/swift/cases", "archive"], input=plain, capture_output=True, timeout=60, env={**os.environ, "LD_LIBRARY_PATH": f"{apks}/swift"}); said = p.stderr.decode().strip()
        ok = p.returncode == 0 and "1 meetings, 1 notes, 1 words, 1 snippets, 2 dictations, 1 recordings, style WhatsApp, tone veryCasual, region unitedStates" in said
        if check("the iPhone app's code reads Android's backup", ok, said[-800:]):
            open("/tmp/iphone.fvbackup", "wb").write(backup.seal(p.stdout, passphrase)); adb("push", "/tmp/iphone.fvbackup", "/data/local/tmp/b"); sh(f"cat /data/local/tmp/b | run-as {APP} sh -c 'cat > files/iphone.fvbackup'")
        return ok
    except Exception as e: return check("the iPhone app's code reads Android's backup", False, repr(e))

def instrumented():
    adb("uninstall", APP)
    for apk in ("app-debug.apk", "app-debug-androidTest.apk"): log(adb("install", "-r", "-g", f"{apks}/{apk}", wait=180).strip()[-60:])
    sh(f"run-as {APP} mkdir -p files/clips")
    for clip in sorted(glob.glob(f"{clips}/*.wav")):
        adb("push", clip, "/data/local/tmp/clip.wav"); sh(f"cat /data/local/tmp/clip.wav | run-as {APP} sh -c 'cat > files/clips/{os.path.basename(clip)}'")
    for test, what in (("cleanupMatchesTheIPhoneApp", "cleanup gives the iPhone app's answers"), ("keepsWhatIsSaved", "keys, dictionary and history are kept"), ("syncKeepsPhonesTheSame", "synced phones end the same"), ("meetingNotesAndUpgrade", "meeting notes follow the rules and old data is kept"), ("featuresFollowTheRules", "learning, insights, minutes and quiet mode follow the iPhone app's rules"),
                       ("languagesFollowTheRules", "the language list keeps what was there, and long texts get paragraphs"), ("backupForTheIPhone", "a backup is written"), ("backupFromTheIPhone", "the iPhone app's backup is taken in")) + (("speechModels", "both offline models download and write speech"),) * (level == 34):
        if test == "backupFromTheIPhone" and not through_the_iphone(): continue
        sh("logcat -c")
        out = sh(f"am instrument -w -e class {APP}.Checks#{test} {APP}.test/androidx.test.runner.AndroidJUnitRunner", 900)
        for line in sh("logcat -d -v raw -s FlowVoiceCheck:I").splitlines():
            if not line.startswith("-----"): log("  ", line)
        if not check(what, "OK (1 test)" in out, "" if "OK (1 test)" in out else out[:900]): log(sh("logcat -d -b crash | tail -40"))
    adb("uninstall", f"{APP}.test"); adb("uninstall", APP)

def bring(language):
    """Downloads a language from the list, which opens with the phone's own ones."""
    if find(f"^Download {language}$", 1) is None:
        for _ in range(6):
            field = boxes()
            if field: break
            scroll()
        if field: enter(field[0], language.lower())
    press(f"^Download {language}$"); press("(?i)^allow$", 1)
    for _ in range(60):
        seen = words()
        if not any(re.match("Downloading|Waiting for", w) for w in seen): break
        time.sleep(2)
    for _ in range(3): scroll(up=True)
    ok = reach(f"^{language}$", 4) is not None and reach("^Remove$", 2) is not None; log("  ", language, "is here" if ok else "did not come", [w for w in words()][:12])
    field = boxes()
    if field: tap(*middle(field[0])); time.sleep(1); sh("input keyevent 123; " + "input keyevent 67 67 67 67 67 67 67 67 67 67 67 67; input keyevent BACK"); time.sleep(1)
    for _ in range(3): scroll(up=True)
    return ok

def say(clip, wait=0.0):
    """A dictation without looking at the screen afterwards, which would stop the service."""
    b = appear()
    if not b: return False
    tap((b[0] + b[2]) // 2, (b[1] + b[3]) // 2); time.sleep(1.2); speak(clip); time.sleep(4 if level > 34 else .8); b = button() or b
    tap(int(b[2] - 24 * density()), (b[1] + b[3]) // 2); time.sleep(wait); return True

def many():
    """Marathi, which comes with Hindi, and Gujarati, which is a download of its own."""
    microphone(False); opened("Settings"); reach("^Languages$", 4); press("^Languages$"); picture("languages-two")
    check("the languages in one download are shown together", find("^Marathi$", 2) is not None and find("^One download, 32 MB$", 1) is not None)
    press("^Marathi$"); picture("languages-marathi"); bring("Gujarati"); picture("languages-gujarati"); back()
    check("more languages can be turned on", reach("^Listens for English, Hindi, Marathi and Gujarati\\.$", 3) is not None, [w for w in words() if "isten" in w])
    for clip in (f"{clips}/marathi-1.wav", f"{clips}/gujarati-1.wav", hindi, english):
        for again in range(3):
            opened("Dictation"); reach("^Start dictation$", 2); press("^Start dictation$"); speak(clip); time.sleep(2); press("^Stop recording$"); time.sleep(6); heard = [n.get("text") or "" for n in screen()]; best = max(heard, key=lambda t: like(t, clip), default="")
            if like(best, clip) >= .5: break
        check(f"finds the language by itself: {os.path.basename(clip)}", like(best, clip) >= .5, f"{like(best, clip):.0%}: {best}")
    opened("Settings"); reach("^Languages$", 4); press("^Languages$"); reach("^Gujarati$", 6)
    for _ in range(4):
        if find("^Remove$", 1) is not None and find("^Gujarati$", 1) is not None: break
        scroll(far=400)
    gone = [n for n in screen() if n.get("text") == "Remove"]; place = find("^Gujarati$", 1)
    below = [n for n in gone if place is not None and middle(n)[1] > middle(place)[1]]
    if below: tap(*middle(below[0])); time.sleep(1); picture("languages-remove"); press("^Remove$")
    time.sleep(2); back(); check("a language can be removed", reach("^Listens for English, Hindi and Marathi\\.$", 3) is not None, [w for w in words() if "isten" in w])

def scratch():
    """Takes back the last dictation, and only that. The page tells what it holds, so the service is left alone."""
    microphone(True); into = chrome()
    if not into: return
    that, text = f"{clips}/scratch.wav", lambda: page.get("words", "")
    def until(test, seconds=12):
        for _ in range(seconds * 4):
            if test(): return True
            time.sleep(.25)
        return False
    def start():
        orders.append("words.value='Keep this.';words.focus();words.setSelectionRange(99,99)"); time.sleep(1.5); into("words"); time.sleep(2)
        for again in range(3):
            if say(english) and until(lambda: len(text()) > 20): return text()
            log("  nothing was written, try", again + 1); time.sleep(6)
        return text()
    first = start(); say(that); gone = until(lambda: text() == "Keep this."); picture("scratched")
    check("\"scratch that\" takes back the last dictation and nothing else", len(first) > 20 and gone, (first, text()))
    time.sleep(6); first = start(); sh("input text x"); time.sleep(.5); changed = text(); say(that, 6); picture("scratch-changed")
    check("text that changed since stays", changed == first + "x" and text() == changed, (changed, text()))
    time.sleep(6); first = start(); time.sleep(61); say(that, 6); picture("scratch-late"); check("after a minute it stays", len(first) > 20 and text() == first, (first, text()))

def paragraphs():
    opened("Dictation"); reach("^Start dictation$", 2); press("^Start dictation$"); speak(f"{clips}/long.wav"); time.sleep(2); press("^Stop recording$"); time.sleep(9); picture("paragraphs")
    best = max((n.get("text") or "" for n in screen()), key=len, default=""); check("a long dictation gets paragraphs", like(best, f"{clips}/long.wav") >= .7 and best.count("\n\n") in (1, 2, 3), best)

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
    press("^Choose languages$"); picture("languages"); check("languages are listed by name", find("^Download English$", 3) is not None and find("Comes with Russian and Ukrainian", 1) is not None)
    bring("English"); bring("Hindi"); picture("downloaded"); back()
    check("TinyASR downloads the chosen languages", reach("^Listens for English and Hindi\\.$", 3) is not None, [w for w in words() if "isten" in w or "ownload" in w])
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
    texts = [n.get("text") or "" for n in screen()]; scroll(); texts += [n.get("text") or "" for n in screen()]
    check("dictates into the box that shows how it works", ok and any(like(t, hindi) >= .5 for t in texts), [t for t in texts if len(t) > 20][:4])
    sh("input keyevent BACK"); sh("input keyevent HOME"); time.sleep(1)

def shortcut():
    """Android's own icon for FlowVoice turns the service off and on. FlowVoice has to say so."""
    sh(f"settings put secure accessibility_button_targets {SERVICE}"); time.sleep(2)
    sh(f"am start -W -n {APP}/.MainActivity"); time.sleep(3); scroll(up=True); scroll(up=True); picture("shortcut")
    check("the app asks to turn off Android's shortcut", find("^Turn off Android's Shortcut$", 3) is not None)
    time.sleep(3); sh("input keyevent HOME"); time.sleep(1); before = on()
    if level <= 30: # Newer versions take a tap on the icon only, and it behaves the same.
        log("  ", sh("cmd accessibility call-system-action 11").strip()[:200]); time.sleep(1.2); off = not on(); time.sleep(4)
        sh("cmd accessibility call-system-action 11"); time.sleep(1.2); again = on()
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

def chrome():
    """Opens the test page. Returns what puts the cursor into one of its two fields."""
    threading.Thread(target=http.server.ThreadingHTTPServer(("", 8123), Page).serve_forever, daemon=True).start()
    sh("am start -a android.intent.action.VIEW -d http://10.0.2.2:8123/ com.android.chrome"); time.sleep(8)
    for pattern in ("(?i)use without an account|no thanks|accept|got it|continue", "(?i)no thanks|got it|not now"):
        if page: break
        press(pattern, 2)
    for _ in range(20):
        if page: break
        time.sleep(1)
    if not check("the test page opens in Chrome", page): picture("chrome"); return None
    press("(?i)^no thanks$", 1)
    def into(which):
        node = [n for n in screen() if "EditText" in n.get("class", "") and (n.get("password") == "true") == (which == "secret") and "8123" not in (n.get("text") or "")]
        if node: tap(*middle(node[0])); time.sleep(2.5)
        return page.get("on") == which
    return into

def browser():
    into = chrome()
    if not into: return
    into("words"); ok = dictate(english, "chrome-listening"); time.sleep(1.5); first = page.get("words", ""); picture("chrome")
    check("dictates into a web page in Chrome", ok and like(first, english) >= .6, first)
    ok = dictate(hindi); time.sleep(1.5); both = page.get("words", "")
    check("adds Hindi after it, with a space", ok and both.startswith(first) and like(both[len(first):], hindi) >= .5 and both[len(first):len(first) + 1].isspace(), both)
    on = into("secret"); time.sleep(1); picture("password")
    check("no button in a password field", on and "FlowVoice button}:" not in sh("dumpsys window windows") and not page.get("secret"), (page.get("on"), button()))

def afterwards():
    opened("Dictation"); sh(f"am start -W -n {APP}/.MainActivity"); time.sleep(3); picture("history")
    sh("input swipe 540 1600 540 500 400"); time.sleep(1) # Looking at the screen brings the set-up card back, which pushes the history down.
    check("dictations are in the history", reach(r"· \d+ words", 4) is not None) # Long dictations in "Your words" push it further down.
    press("^Words$"); picture("dictionary")
    sh("cmd uimode night yes"); time.sleep(2); press("^Settings$"); picture("settings-dark"); sh("cmd uimode night no")
    log(sh(f"dumpsys meminfo {APP} | grep -E 'TOTAL PSS|TOTAL:' ; dumpsys meminfo {APP}:speech | grep -E 'TOTAL PSS|TOTAL:'"))
    crash = sh("logcat -d -b crash")
    check("nothing crashed", APP not in crash, crash[-1500:] if APP in crash else "")

def sign_in():
    """Signs in through the browser at the stand-in server and takes over what an iPhone left there."""
    account.start(); opened("Settings")
    ok = reach("^Sign in with Google$"); scroll(far=400); picture("account"); press("^Sign in with Google$"); time.sleep(6)
    for pattern in ("(?i)use without an account|no thanks|accept|got it", "(?i)no thanks|got it|not now"):
        if find("^Continue as Test Person$", 2) is None: press(pattern, 1)
    picture("sign-in"); press("^Continue as Test Person$"); time.sleep(3); press("(?i)^continue$|^open$", 1); time.sleep(6)
    check("signs in through the browser", ok is not None and find("^test@example.com$", 4) is not None and not account.problems, account.problems); picture("signed-in"); scroll(far=400)
    state = find("^Up to date", 15)
    if state is None and press("^Turn on sync$", 1): log("  sync needed a second try"); state = find("^Up to date", 15)
    check("a phone that signs in joins the account's sync", state is not None, [w for w in words() if "sync" in w.lower()][:4])
    opened("Notes"); check("a note from the iPhone is here", find("^Lamp from the iPhone$", 5) is not None); picture("notes")
    opened("Meetings"); check("a meeting from the iPhone is here", reach("^Fee talk from the iPhone$", 4) is not None)
    press("^Fee talk from the iPhone$"); ok = find("The fee stays the same", 4) is not None; picture("meeting-iphone"); reach("^Send the letter$", 3)
    box = [n for n in screen() if n.get("checkable") == "true"]
    if box: tap(*middle(box[0]))
    time.sleep(7); done = json.loads(account.items("meet")["meet/0b9a0000-0000-4000-8000-000000000002"]["detail"])
    check("an action point ticked here reaches the iPhone", ok and done["actions"][0]["isCompleted"], done["actions"])
    back()
    held = [i["text"] for i in account.items("hist").values()]
    check("dictations reach the account, encrypted", any(like(t, english) >= .6 for t in held) and not any("lamp" in r["body"] for r in account.rows.values()), held[:3])
    check("the writing wishes from the iPhone are not sent back changed", account.items("set")["set/instructions"] == {"value": "British spelling"})

def write():
    """Notes and snippets."""
    opened("Notes"); press("^Type one$"); fields = [n for n in screen() if "EditText" in n.get("class", "")]
    if len(fields) > 1: tap(*middle(fields[1])); time.sleep(1); sh("input text 'Call%sthe%sbank%stomorrow'"); time.sleep(1)
    picture("note"); back(); check("a typed note is saved with a title", find("^Call .* bank tomorrow$", 4) is not None)
    for again in range(3):
        press("^Speak a note$"); speak(english); time.sleep(2 if level < 35 else 4); press("^Finish note$"); time.sleep(5)
        spoken = [n.get("text") or "" for n in screen()]
        if any(like(t, english) >= .6 for t in spoken): break
    check("a spoken note is saved and opened", any(like(t, english) >= .6 for t in spoken), [t for t in spoken if len(t) > 15][:3]); picture("note-spoken"); back()
    opened("Words"); press("^Snippets$"); press("^Add a snippet$"); fields = [n for n in screen() if "EditText" in n.get("class", "")]
    if len(fields) > 1:
        tap(*middle(fields[0])); time.sleep(1); sh("input text 'my%saddress'"); fields = [n for n in screen() if "EditText" in n.get("class", "")]
        tap(*middle(fields[1])); time.sleep(1); sh("input text '12,%sMG%sRoad'"); time.sleep(1)
    picture("snippet"); press("^Save$"); check("a snippet is saved", find("^“my address”$", 4) is not None); picture("snippets")
    account.put("note/0b9a0000-0000-4000-8000-000000000009", text="Written later on the PC", created="1767225600000")
    opened("Settings"); reach("^Sync now$"); press("^Sync now$"); time.sleep(6)
    notes = [i["text"] for i in account.items("note").values()]
    check("notes and snippets reach the account", any(re.match("Call .* bank tomorrow$", n) for n in notes) and {"trigger": "my address", "text": "12, MG Road"} in account.items("snip").values(), (notes, list(account.items("snip").values())))
    opened("Notes"); check("a later note from the PC arrives", find("^Written later on the PC$", 4) is not None)

def again():
    """Signs out and in again. This time the page goes straight back to the app, without anything to press."""
    opened("Settings"); ok = reach("^Sign out$"); out = False; account.known[0] = True
    for _ in range(3): # While it syncs, the buttons wait.
        find("^Up to date", 10); press("^Sign out$", 2); out = find("^Signed out on this phone", 3) is not None
        if out: break
    press("^Sign in with Google$"); time.sleep(8); picture("signed-in-again")
    check("signs in again when the browser already knows the person", ok is not None and out and find("^test@example.com$", 3) is not None and find("^Up to date", 10) is not None)
    if find("^test@example.com$", 1) is None: back()

def recording(): return "MeetingService" in sh(f"dumpsys activity services {APP}") and "isForeground=true" in sh(f"dumpsys activity services {APP}/.meeting.MeetingService")
def notes_done(seconds=120):
    """Waits until no meeting is being worked on."""
    for _ in range(seconds // 4):
        if find("Turning the recording|Getting ready|Writing the summary|Waiting to be turned", 1) is None: return True
        time.sleep(3)

def meeting():
    """Records with the screen off and FlowVoice closed, stops from the notification, and reads the notes."""
    opened("Meetings"); press("^Record$"); picture("meeting-explained"); ok = find("Android doesn.t let apps record the other people", 2) is not None
    for node in reversed([n for n in screen() if n.get("text") == "Record"][-1:]): tap(*middle(node))
    time.sleep(2); asked = press("(?i)^allow$", 2); time.sleep(2); check("asks to show notifications, which have the Stop button", asked or level < 33)
    check("says what a recording can hear before the first one", ok and recording()); picture("meeting-recording")
    speak(english); press("^Mark this moment", 2); sh("input keyevent SLEEP"); time.sleep(2); speak(hindi); time.sleep(1)
    sh("input keyevent WAKEUP; wm dismiss-keyguard; input keyevent HOME"); time.sleep(1)
    task = re.search(r"Task(?:Record)?\{[^}]*#(\d+)[^}]*com.jugaltaneja.flowvoice", sh("dumpsys activity activities"))
    if task: log("  closing task", task.group(1), sh(f"am stack remove {task.group(1)} || am task remove {task.group(1)}").strip()[:100])
    time.sleep(2); check("recording goes on when FlowVoice is closed", recording()); speak(english); time.sleep(2)
    # The running clock in the notification keeps the screen from being read, so its button is found by place.
    wide, high = map(int, re.findall(r"(\d+)x(\d+)", sh("wm size"))[-1]); ok = False
    for stop in {30: (.486, .505, .47), 33: (.572, .59, .555)}.get(level, (.431, .45, .415)):
        sh("cmd statusbar expand-notifications"); time.sleep(2)
        if level in (30, 33): tap(int(wide * (.923 if level == 30 else .891)), int(high * (.386 if level == 30 else .48))); time.sleep(1.5)
        picture("meeting-notification"); tap(int(wide * (.085 if level == 30 else .2)), int(high * stop)); time.sleep(2); sh("cmd statusbar collapse")
        if "String (Recording Meeting" not in sh("dumpsys notification --noredact"): ok = True; break
    if not check("the notification's Stop button ends the recording", ok): opened("Meetings"); press("^Stop$", 3)
    ok = True
    time.sleep(2); sh("cmd statusbar collapse"); opened("Meetings"); notes_done(); picture("meetings")
    press("^Meeting · |^0:\\d\\d$", 2); time.sleep(1.5); picture("meeting-notes")
    texts = words()
    for _ in range(4): scroll(); texts += words()
    picture("meeting-transcript"); joined = " ".join(texts)
    check("a meeting becomes text, with the screen off and the app closed", ok and like(joined, english) >= .6 and like(joined, hindi) >= .5, [t for t in texts if len(t) > 25][:6])
    check("it has a summary, a player and the marked moment", any("Play the recording" in t for t in texts) and "Marked moments" in texts and not any("No summary" in t for t in texts))
    for _ in range(5): scroll(up=True)
    press("^Play the recording$"); time.sleep(1.5); playing = re.findall(r"MediaPlayer.*state:started.*", sh("dumpsys audio")); check("the recording plays", playing, playing[:1]); sh("input keyevent MEDIA_PAUSE"); back()
    # The phone dies in the middle of a recording.
    opened("Meetings"); press("^Record$"); time.sleep(2); speak(hindi); time.sleep(12); sh(f"am force-stop {APP}"); time.sleep(1); opened("Meetings"); time.sleep(2); notes_done()
    press("^Meeting · ", 2); time.sleep(1.5); picture("meeting-recovered"); texts = words(); scroll(); texts += words()
    check("a recording cut off by a crash is kept and written", any("cut off" in t for t in texts) and like(" ".join(texts), hindi) >= .5, [t for t in texts if len(t) > 25][:5]); back()
    # A force-stop also takes the accessibility permission away.
    sh(f"settings put secure enabled_accessibility_services {SERVICE}; settings put secure accessibility_enabled 1")
    opened("Settings"); reach("^Sync now$"); press("^Sync now$"); time.sleep(6)
    sent = [json.loads(i["detail"]) for i in account.items("meet").values()]
    check("meeting text reaches the account in the iPhone's form", sum(any(like(s["text"], hindi) >= .3 or like(s["text"], english) >= .3 for s in m["segments"]) for m in sent) >= 2 and all({"title", "summary", "takeaways", "language", "duration", "segments", "actions", "highlights"} <= set(m) for m in sent), [m["title"] for m in sent])

def calendar():
    """A reminder for a meeting in the phone's own calendar, with a made-up account."""
    sync = "caller_is_syncadapter=true&account_name=test&account_type=LOCAL"
    sh(f"content insert --uri 'content://com.android.calendar/calendars?{sync}' --bind account_name:s:test --bind account_type:s:LOCAL --bind name:s:test --bind calendar_displayName:s:test --bind calendar_access_level:i:700 --bind ownerAccount:s:test --bind visible:i:1 --bind sync_events:i:1 --bind calendar_timezone:s:UTC")
    number = re.findall(r"_id=(\d+)", sh("content query --uri content://com.android.calendar/calendars --projection _id"))
    if not check("the emulator has a calendar", number): return
    def event(title, minutes, place=""):
        at = int(sh("date +%s")) * 1000 + int(minutes * 60000)
        for address in (place, place.replace(":", "\\:")): # Versions of Android differ in how a colon is written here.
            out = sh(f"content insert --uri content://com.android.calendar/events --bind calendar_id:i:{number[-1]} --bind title:s:{title} --bind dtstart:l:{at} --bind dtend:l:{at + 1800000} --bind eventTimezone:s:UTC" + (f" --bind 'eventLocation:s:{address}'" if place else ""))
            kept = sh("content query --uri content://com.android.calendar/events --projection title:eventLocation:dtstart"); log("  ", title, out.strip()[:300], "|", [x for x in kept.splitlines() if title in x])
            if title in kept: break
    event("Dentist", 2.2); event("Budget", 2.5, "https://meet.google.com/abc-defg-hij"); opened("Meetings"); press("^Turn on reminders$")
    for _ in range(2): press("(?i)^allow$", 2)
    sh("appops set com.jugaltaneja.flowvoice SCHEDULE_EXACT_ALARM allow"); time.sleep(1)
    check("the next meetings are shown", find("^Budget$", 5) is not None and find("^Dentist$", 1) is not None); picture("calendar")
    sh("input keyevent HOME"); opened("Meetings"); sh("input keyevent HOME"); note = ""
    for _ in range(40):
        note = sh("dumpsys notification --noredact")
        if re.search("android.title=String \\(Budget\\)", note): break
        time.sleep(5)
    check("a reminder appears for the meeting and not for the dentist", "String (Budget)" in note and "String (Dentist)" not in note)
    sh("cmd statusbar expand-notifications"); time.sleep(2); picture("reminder"); press("^Budget$", 3); time.sleep(4)
    # The first time, FlowVoice says what it records before it starts.
    asked = find("^Before you record$", 2) is not None; starts = [middle(n) for n in screen() if "Record" in (n.get("text"), n.get("content-desc"))]
    if asked and starts: tap(*max(starts, key=lambda at: at[1])); time.sleep(4)
    picture("reminder-recording")
    check("its tap starts recording under the meeting's name", recording() and "String (Recording Budget" in sh("dumpsys notification --noredact")); press("^Stop$", 2); time.sleep(4)

def boxes(): return [n for n in screen() if "EditText" in n.get("class", "")]
def enter(node, text):
    """Types into a field and closes the keyboard, which hides half of the page."""
    tap(*middle(node)); time.sleep(1); sh(f"input text '{text}'"); time.sleep(1)
    if keyboard(): sh("input keyevent BACK") # Without a keyboard it would leave the page.
    time.sleep(1)
def dim():
    """How bright the screen is, from 0 to 255."""
    from PIL import Image
    return sum(Image.open(io.BytesIO(subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True, timeout=40).stdout)).convert("L").resize((1, 1)).getdata())
def saved(ending):
    """Presses Save in Android's own file window and fetches the file."""
    before = set(sh("ls /sdcard/Download").split("\n")); time.sleep(2)
    if not press("(?i)^save$", 8): picture("no-save"); return b""
    for _ in range(15):
        time.sleep(1); new = [f for f in set(sh("ls /sdcard/Download").split("\n")) - before if f.strip().endswith(ending)]
        if new: time.sleep(2); return subprocess.run(["adb", "exec-out", f"cat '/sdcard/Download/{new[0].strip()}'"], capture_output=True, timeout=60).stdout
    picture("not-saved"); return b""

def minutes():
    """Minutes of the meeting from the iPhone, from a template, as PDF and as Word."""
    import pypdf, zipfile
    opened("Meetings"); reach("^Fee talk from the iPhone$", 4); press("^Fee talk from the iPhone$"); press("^More actions$"); press("^Write minutes")
    press("^Template$"); press("^Audit discussion$"); press("^Add the whole transcript$"); picture("minutes")
    press("^Save on phone$"); data = saved(".pdf"); text = ""
    if data: text = " ".join(page.extract_text() for page in pypdf.PdfReader(io.BytesIO(data)).pages)
    want = ["Fee talk from the iPhone", "Audit discussion", "Evidence reviewed", "Outstanding queries", "Send the letter", "The fee stays the same this year"]
    check("minutes are saved as a PDF", all(w in text for w in want), text or len(data))
    press("^Word$"); press("^Save on phone$"); data = saved(".docx"); text = ""
    if data: text = zipfile.ZipFile(io.BytesIO(data)).read("word/document.xml").decode(); xml.fromstring(text)
    check("minutes are saved for Word", all(w in text for w in want), len(data)); back()
    press("^More actions$"); press("^Search the transcript$"); field = reach("^Search the transcript$", 4)
    if field is not None: enter(field, "stays")
    check("the transcript can be searched", reach("^1 of 1 parts$", 3) is not None); picture("transcript-search"); back()

def services_on():
    """Sets up ElevenLabs and a text service of one's own. Both are stand-ins on this computer."""
    services.start(); log(adb("install", "-r", "-g", f"{apks}/app-release.apk", wait=180).strip()[-60:])
    for _ in range(6):
        opened("Settings"); time.sleep(2)
        if find("^Privacy Mode$", 2) is not None: break
        press("(?i)^(wait|close app|ok|got it)$", 1)
    reach("^ElevenLabs Scribe$"); press("^ElevenLabs Scribe$"); scroll(far=600); field = [n for n in boxes()]
    if field: enter(field[0], services.KEY)
    press("^Test$"); check("the ElevenLabs key is checked", find("^Account verified", 4) is not None, services.problems); picture("elevenlabs")
    reach("^Look for newer models$"); press("^Look for newer models$"); check("newer models are found", find("^Found 3\\.$", 4) is not None)
    press("^Words as you speak$"); press("^Model for live words$"); check("live models are offered apart from the others", find("^scribe_v4_live$", 2) is not None and find("^scribe_v4_test$", 1) is None); press("^Close$")
    reach("^Rewrite and translate with$"); press("^Rewrite and translate with$"); press("^Custom service$"); reach("^Learn from my corrections$")
    for _ in range(4):
        if find("^Address$", 1) is not None: break
        scroll(up=True, far=300)
    field = [n for n in boxes()]; picture("text-service")
    if field: enter(field[0], "http://10.0.2.2:8788/v1")
    press("^Choose from its list$"); press("^test-model$"); check("a model is picked from the service's own list", any(a == ("models", "text") for a in services.asked) and find("^test-model$", 3) is not None)
    reach("^Learn from my corrections$"); press("^Learn from my corrections$")

def microphone(on):
    """The app's pages look different while the button is off, and looking at the screen turns it off for a moment. So it is on only where it is used."""
    sh(f"settings put secure enabled_accessibility_services {SERVICE}; settings put secure accessibility_enabled 1" if on else "settings delete secure enabled_accessibility_services; settings put secure accessibility_enabled 0"); time.sleep(3)

def inside(name=None):
    """One dictation in the app. Returns what was on the screen while speaking, and after."""
    opened("Dictation"); reach("^Start dictation$", 2); press("^Start dictation$"); speak(english); during = words()
    if name: picture(name)
    press("^Stop recording$"); time.sleep(6); return during, words()

def live():
    for again in range(3):
        during, after = inside("live"); got = any(t == services.LIVE[-1] for t in during)
        if got: break
    check("words appear while speaking", got, [t for t in during if "call" in t]); check("the confirmed words are written", any(t == services.LIVE[-1] for t in after) and services.count("speech") == 0, [t for t in after if "call" in t])
    services.mode["live"] = "broken"; after = inside()[1]
    check("a broken live connection loses nothing", any(t.endswith(services.WHOLE) or t == services.WHOLE for t in after) and services.count("speech") == 1, [t for t in after if "call" in t])
    services.mode["live"] = "silent"; after = inside()[1]; check("neither does one that never answers", services.count("speech") == 2, services.asked[-3:])
    services.mode["live"] = "good"; check("ElevenLabs is asked in the right way", not services.problems, services.problems); services.problems.clear()

def select(text="the meeting are tomorrow"):
    """What Android's text selection menu opens."""
    log("  ", sh(f"cmd package query-activities --brief -a android.intent.action.PROCESS_TEXT -t text/plain | grep {APP}").strip())
    sh("input keyevent HOME"); log(sh("am start -a android.intent.action.PROCESS_TEXT -t text/plain --es android.intent.extra.PROCESS_TEXT '%s' %s" % (text, APP)).strip()[-200:]); time.sleep(3); picture("edit")
    press("^Proofread$"); check("proofreads selected text", find("^The meetings are tomorrow\\.$", 5) is not None); press("^Undo$"); check("an edit can be undone", find(f"^{text}$", 3) is not None)
    press("^To Hindi$"); ok = find("^कल मीटिंग है।$", 5) is not None; press("^To Hinglish$"); check("translates it", ok and find("^Kal meeting hai\\.$", 5) is not None); picture("edit-translated")
    press("^Say what should change$"); speak(english); press("^Finish speaking$"); time.sleep(4)
    asked = [a for a in services.asked if a[0] == "text"][-1:]; check("a spoken wish changes it", find("^Changed\\.$", 4) is not None and asked and services.LIVE[-1] in asked[0][3], asked); picture("edit-spoken")
    for _ in range(3): press("^Undo$", 1)
    press("^Professional$"); first = find("^Kindly note that", 5) is not None; picture("edit-style"); press("^WhatsApp$"); second = find("^Heads up", 5) is not None
    sent = [json.loads(a[3])["text"] for a in services.asked if a[0] == "text"][-2:]
    check("a style rewords the text, and another one starts from the same text", first and second and sent == [text, text], (first, second, sent)); press("^Close$")

def alone():
    """Styles without a text service, on a phone where nothing is set up yet."""
    log(adb("install", "-r", "-g", f"{apks}/app-release.apk", wait=180).strip()[-60:])
    for _ in range(4): # A new emulator may put its home screen over the window.
        sh("input keyevent HOME"); sh("am start -a android.intent.action.PROCESS_TEXT -t text/plain --es android.intent.extra.PROCESS_TEXT 'Can you send the report tomorrow?' " + APP); time.sleep(4)
        if find("^Professional$", 2) is not None: break
    press("^Professional$"); said = find("^No change\\. Without a text service", 4) is not None; picture("edit-alone")
    press("^Email$"); check("without a text service a style says what it can do", said and find("^Hello,", 4) is not None and find("^Email · capitals", 2) is not None); press("^Close$")

def own():
    """Rewrites selected text in an ordinary app's own field, such as WhatsApp has, from the floating microphone's menu."""
    microphone(True); sh("input keyevent HOME"); time.sleep(1); sh("am start -a android.settings.APP_SEARCH_SETTINGS"); time.sleep(5)
    field = next(iter(boxes()), None)
    if field is not None: tap(*middle(field)); time.sleep(2)
    sh("input text 'the%smeeting%sare%stomorrow'"); time.sleep(3)
    if level > 30: sh("input keycombination 113 29")
    elif field is not None: x, y = middle(field); left = int(re.findall(r"\d+", field.get("bounds"))[0]) + 60; sh(f"input swipe {left} {y} {left} {y} 900") # One word, by a long press.
    time.sleep(2); b = appear()
    if b: x, y = (b[0] + b[2]) // 2, (b[1] + b[3]) // 2; sh(f"input swipe {x} {y} {x} {y} 900"); time.sleep(1.5)
    picture("own-menu"); text = sh("dumpsys window windows"); at = text.find("FlowVoice menu}:"); m = re.search(r"\bm?[fF]rame=\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]", text[at:at + 6000]) if at > 0 else None
    if m: f = list(map(int, m.groups())); tap((f[0] + f[2]) // 2, int(f[1] + (8 + 3 * 48 + 24) * density())); time.sleep(4) # The fourth line.
    ok = find("^Kindly note that", 5) is not None; picture("own-edit"); node = find("^Replace$", 2); time.sleep(4)
    if node is not None: tap(*middle(node))
    time.sleep(5); picture("own-replaced"); now = [n.get("text") or "" for n in boxes()]
    check("a style from the menu rewords selected text in an app's own field", ok and any("Kindly note that the meetings are tomorrow." in t for t in now) and (level <= 30 or not any("the meeting are" in t for t in now)), now) or log(sh("logcat -d -s FlowVoice")[-600:])
    microphone(False)

def learn():
    """Edits selected text with the floating microphone, and corrects a dictated word."""
    microphone(True); into = chrome()
    if not into: return
    def order(script): orders.append(script); time.sleep(1.6)
    into("words"); order("words.value='the meeting are tomorrow';words.focus();words.select()"); b = appear()
    if b: x, y = (b[0] + b[2]) // 2, (b[1] + b[3]) // 2; sh(f"input swipe {x} {y} {x} {y} 900"); time.sleep(1.5)
    picture("menu"); text = sh("dumpsys window windows"); at = text.find("FlowVoice menu}:"); m = re.search(r"\bm?[fF]rame=\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]", text[at:at + 6000]) if at > 0 else None
    if check("holding the microphone opens its menu", m): f = list(map(int, m.groups())); tap((f[0] + f[2]) // 2, int(f[1] + 32 * density())); time.sleep(3)
    press("^Proofread$"); ok = find("^The meetings are tomorrow\\.$", 5) is not None; picture("menu-edit"); node = find("^Replace$", 2); time.sleep(4) # Looking at the screen stops the service for a moment.
    if node is not None: tap(*middle(node))
    for _ in range(12):
        time.sleep(1)
        if page.get("words") == "The meetings are tomorrow.": break
    check("the edit takes the place of the selected text", ok and page.get("words") == "The meetings are tomorrow.", page.get("words")) or log(sh("logcat -d -s FlowVoice")[-600:]); picture("replaced")
    services.mode["live"] = "broken"; order("words.value='';words.focus()"); into("words"); ok = dictate(english); time.sleep(1.5); first = page.get("words", "")
    sh("input keyevent 21 21 21 21 21 21"); sh("input keyevent 67 67 67 67 67"); sh("input text yntra"); time.sleep(1.5); after = page.get("words", ""); time.sleep(4.5); picture("learned")
    services.mode["live"] = "good"; microphone(False); opened("Words"); found = reach("^zyntra$", 3) is not None; picture("learned-word")
    check("a corrected word goes into the dictionary", ok and after == "Please call zyntra today" and found and find("^Learned from your correction$", 2) is not None, (first, after))

def history():
    opened("Dictation"); node = reach("^More actions$", 5); press("^See insights$", 1) or (scroll(up=True), press("^See insights$", 2)); ok = find("active day", 3) is not None; picture("insights")
    check("insights count the words", ok and any(re.match(r"\d+ words?$", w) for w in words()), [w for w in words() if "word" in w][:5]); back()
    reach("^More actions$", 5); press("^More actions$"); picture("history-menu"); press("^Edit and rewrite$"); press("^Email$"); time.sleep(2); changed = find("^Hello,", 4) is not None; picture("rewrite"); reach("^Save$"); press("^Save$"); time.sleep(1)
    check("an old dictation is rewritten and saved", changed and reach("^Hello,", 4) is not None)
    for _ in range(3): scroll(up=True)
    reach("^More actions$", 5); press("^More actions$"); press("^Tidy again$"); time.sleep(3); check("it can be tidied again", reach("^Tidied again", 2) is not None and find("^Hello,", 1) is None)

def keep():
    """A backup through Android's own file window, and back."""
    import plistlib
    opened("Settings"); reach("^Backup and storage$"); press("^Backup and storage$"); field = boxes()
    if field: enter(field[0], "correct-horse-battery")
    picture("backup"); press("^Save a backup$"); data = saved(".fvbackup")
    try: all = plistlib.loads(backup.open_(data, "correct-horse-battery")); ok = all["version"] == 1 and len(all["dictationRecordRows"]) >= 1 and all["dictionaryEntryRows"][0]["term"] == "zyntra" and services.KEY not in str(all)
    except Exception as e: all, ok = repr(e), False
    check("a backup is saved, encrypted and without keys", ok, str(all)[:600]); time.sleep(1)
    press("^Open one$"); time.sleep(6); name = "^FlowVoice-.*\\.fvbackup$"; ok = False
    for _ in range(3):
        node = find(name, 4)
        if node is None: break
        touch(*middle(node)); time.sleep(4)
    picture("backup-picked"); ok = reach("^Add what is missing$", 4) is not None; picture("backup-open"); press("^Add what is missing$"); time.sleep(6)
    for _ in range(4): scroll(up=True)
    check("it opens again and adds nothing twice", ok and find("^Added 0\\.", 5) is not None, [w for w in words() if len(w) > 30][:3]); picture("backup-done"); back()

def outside():
    """Starting from outside the app, Privacy Mode and the dark look."""
    tile = f"{APP}/.DictateTile"; sh("input keyevent HOME"); log("  ", sh(f"cmd statusbar add-tile {tile}; sleep 2; cmd statusbar click-tile {tile}").strip()[:200]); time.sleep(4)
    check("the Quick Settings tile starts a dictation", find("Tap to finish$", 3) is not None); picture("tile"); press("^Cancel$"); sh("cmd statusbar collapse")
    if "restarting" in adb("root") or "already" in adb("root"):
        time.sleep(3); adb("wait-for-device"); sh("input keyevent HOME"); sh(f"am start -n {APP}/.QuickActivity -a {APP}.NOTE"); time.sleep(4); check("the quick note shortcut starts a note", find("^Finish note$", 3) is not None); picture("shortcut-note"); press("^Cancel$")
        sh(f"am start -n {APP}/.QuickActivity -a {APP}.MEETING"); time.sleep(4); check("the meeting shortcut asks before the first recording", find("Before you record|Android doesn.t let apps record", 3) is not None); press("^Cancel$|^Not now$|^Close$", 1)
    log("  shortcuts:", len(re.findall("ShortcutInfo {id=(?:dictate|note|meeting)", sh(f"dumpsys shortcut | grep -A400 {APP}"))))
    opened("Settings")
    for _ in range(8): scroll(up=True)
    press("^Privacy Mode$"); picture("privacy"); before = len(services.asked); opened("Dictation"); scroll(up=True); scroll(up=True); reach("^Start dictation$", 2); press("^Start dictation$"); said = find("^Privacy Mode is on", 3) is not None
    check("Privacy Mode sends nothing", said and len(services.asked) == before, services.asked[before:]); opened("Settings")
    for _ in range(8): scroll(up=True)
    press("^Privacy Mode$"); bright = dim(); reach("^Light or dark$", 14); press("^Light or dark$"); press("^Dark$"); time.sleep(1); dark = dim(); picture("dark"); check("the dark look can be chosen", dark < 90 < bright, (bright, dark))

level = int(sh("getprop ro.build.version.sdk"))
sh("am set-debug-app --persistent com.android.chrome; echo 'chrome --disable-fre --no-default-browser-check --no-first-run' > /data/local/tmp/chrome-command-line; pm grant com.android.chrome android.permission.POST_NOTIFICATIONS")
sh("settings put global window_animation_scale 0; settings put global transition_animation_scale 0; settings put global animator_duration_scale 0; settings put secure show_ime_with_hard_keyboard 1; settings put global hide_error_dialogs 1; svc power stayon true; input keyevent 82")
steps = {"dictation": [setup, first_try, shortcut,
    lambda: native("Messages", "am start -a android.intent.action.SENDTO -d sms:5551234", english, ("(?i)skip|not now|use messages without|no thanks",)),
    lambda: native("Settings", "am start -a android.settings.APP_SEARCH_SETTINGS", hindi),
    browser, afterwards], "languages": [setup, many, paragraphs, scratch, afterwards], "account": [setup, sign_in, minutes, write, again, calendar, instrumented], "meeting": [setup, sign_in, meeting, afterwards],
    "features": [services_on, live, history, outside, afterwards], "editing": [alone, services_on, select, learn, own, keep, afterwards]}[part]
for step in steps:
    try: step()
    except Exception as e: check(getattr(step, "__name__", "step"), False, repr(e))
bad = [n for n, ok in results if not ok]
log(f"RESULT {len(results) - len(bad)} of {len(results)} checks passed", bad)
sys.exit(bool(bad))
