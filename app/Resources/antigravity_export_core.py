#!/usr/bin/env python3
"""Antigravity export core: export the last N turns of a local Google Antigravity
conversation (desktop app, IDE or the `agy` CLI) to Markdown.
One turn = one message you sent + every text reply the agent gave to it.

Usage:
  antigravity_export_core.py list [--json]
  antigravity_export_core.py N|all [--session id] [--folder dir] [--json]
  antigravity_export_core.py p [--session id] [--json]
With --json the last line of output is one JSON object.

Where Antigravity keeps conversations (same layout under each root):
  ~/.gemini/antigravity        desktop app
  ~/.gemini/antigravity-ide    IDE
  ~/.gemini/antigravity-cli    agy CLI
  brain/<id>/.system_generated/logs/transcript_full.jsonl   readable log (preferred)
  brain/<id>/.system_generated/logs/transcript.jsonl        shortened readable log
  conversations/<id>.db                                     SQLite, protobuf steps
  conversations/<id>.pb                                     AES-GCM encrypted protobuf
  annotations/<id>.pbtxt                                    title: "..."
Python 3.8+ standard library only (it runs on macOS's /usr/bin/python3).
"""
import argparse, datetime, json, os, re, sqlite3, sys

# ---- messages begin ----
FOLDER = "~/Documents/Chat-Exports"
MSG = {
    "untitled": "(Untitled conversation)",
    "turn": "Turn {i}",
    "user": "User",
    "no_reply": "(No text reply)",
    "no_session": "No Antigravity conversations found (looked in ~/.gemini/antigravity, antigravity-ide and antigravity-cli).",
    "not_found": "That Antigravity conversation is gone. Pick another one.",
    "unreadable": "Could not read this conversation: {err}",
    "bad_args": "Turn count must be a positive integer or 'all'.",
    "empty": "This conversation has no complete turns yet.",
    "generating": "Antigravity is still replying. Wait until it finishes.",
    "saved_all": "Exported all {n} turns",
    "saved": "Exported {name}",
    "only": " (conversation has only {n})",
    "all_tag": "All",
    "last_tag": "Last",
}


def rounds_name(n):
    return "1 turn" if n == 1 else "{} turns".format(n)


def file_tag(every, n):
    return "{}{}".format(MSG["all_tag"] if every else MSG["last_tag"], n)
# ---- messages end ----

SURFACES = (("app", "~/.gemini/antigravity"),
            ("ide", "~/.gemini/antigravity-ide"),
            ("cli", "~/.gemini/antigravity-cli"))
UUID = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", re.I)
LOGS = os.path.join(".system_generated", "logs")
USER_STEP, REPLY_STEP = 14, 15      # step types in .db / .pb
USER_REQUEST = re.compile(r"<USER_REQUEST>(.*?)</USER_REQUEST>", re.S)


# MARK: - finding conversations

def _mtime(*paths):
    best = 0.0
    for p in paths:
        try:
            best = max(best, os.path.getmtime(p))
        except OSError:
            pass
    return best


def find_all(home=None):
    """Every conversation on disk: {id: {surface, root, sources: [(kind, path)], mtime}}.
    The same id can show up under two roots (agy imports app conversations); the newest copy wins."""
    home = home or os.path.expanduser("~")
    found = {}
    for surface, rel in SURFACES:
        root = os.path.join(home, rel[2:])
        if not os.path.isdir(root):
            continue
        per = {}
        brain = os.path.join(root, "brain")
        if os.path.isdir(brain):
            for sid in os.listdir(brain):
                if not UUID.match(sid):
                    continue
                for name in ("transcript_full.jsonl", "transcript.jsonl"):
                    p = os.path.join(brain, sid, LOGS, name)
                    if os.path.isfile(p):
                        per.setdefault(sid, []).append(("jsonl", p))
        conv = os.path.join(root, "conversations")
        if os.path.isdir(conv):
            for name in sorted(os.listdir(conv)):
                stem, ext = os.path.splitext(name)
                if UUID.match(stem) and ext in (".db", ".pb"):
                    per.setdefault(stem, []).append((ext[1:], os.path.join(conv, name)))
        for sid, sources in per.items():
            order = {"jsonl": 0, "db": 1, "pb": 2}
            sources.sort(key=lambda s: order[s[0]])
            paths = [p for _, p in sources] + [p + "-wal" for k, p in sources if k == "db"]
            item = {"id": sid, "surface": surface, "root": root, "sources": sources, "mtime": _mtime(*paths)}
            if sid not in found or item["mtime"] > found[sid]["mtime"]:
                found[sid] = item
    return found


def recent(home=None):
    return sorted(find_all(home).values(), key=lambda c: c["mtime"], reverse=True)


def annotation_title(root, sid):
    try:
        with open(os.path.join(root, "annotations", sid + ".pbtxt"), encoding="utf-8", errors="replace") as f:
            text = f.read()
    except OSError:
        return ""
    m = re.search(r'\btitle\s*:\s*"((?:\\.|[^"\\])*)"', text)
    if not m:
        return ""
    raw = m.group(1)
    try:   # pbtxt escapes non-ASCII as octal bytes
        return raw.encode("latin-1", "backslashreplace").decode("unicode_escape").encode("latin-1").decode("utf-8").strip()
    except (UnicodeError, ValueError):
        return raw.strip()


# MARK: - text helpers

def clean_user(text):
    blocks = USER_REQUEST.findall(text or "")
    text = "\n\n".join(b.strip() for b in blocks) if blocks else (text or "")
    return text.strip()


def json_text(value):
    if isinstance(value, str):
        return value.strip()
    if isinstance(value, dict):
        for key in ("text", "value", "response", "content", "userResponse"):
            if key in value:
                t = json_text(value[key])
                if t:
                    return t
        return ""
    if isinstance(value, list):
        return "\n".join(t for t in (json_text(v) for v in value) if t)
    return ""


def add(turns, role, text, when=None):
    if role == "user":
        text = clean_user(text)
        if text:
            turns.append({"user": text, "replies": [], "time": when})
    elif turns and text and text.strip():
        turns[-1]["replies"].append(text.strip())


# MARK: - readable transcript (.jsonl)

def turns_from_jsonl(path):
    turns = []
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            try:
                d = json.loads(line)
            except ValueError:
                continue
            if not isinstance(d, dict):
                continue
            kind = str(d.get("type") or "").replace("CORTEX_STEP_TYPE_", "")
            when = d.get("created_at") or d.get("createdAt")
            if kind == "USER_INPUT" and d.get("source", "USER_EXPLICIT") == "USER_EXPLICIT":
                add(turns, "user", json_text(d.get("content") or d.get("userInput") or ""), when)
            elif kind == "PLANNER_RESPONSE":
                add(turns, "reply", json_text(d.get("content") or d.get("response") or d.get("plannerResponse") or ""))
    return turns


# MARK: - protobuf (.db steps and decrypted .pb)

def _varint(data, i):
    out = shift = 0
    while i < len(data) and shift < 70:
        b = data[i]
        i += 1
        out |= (b & 0x7F) << shift
        if not b & 0x80:
            return out, i
        shift += 7
    raise ValueError("bad varint")


def fields(data):
    i = 0
    while i < len(data):
        tag, i = _varint(data, i)
        num, wire = tag >> 3, tag & 7
        if num == 0:
            raise ValueError("field 0")
        if wire == 0:
            v, i = _varint(data, i)
        elif wire == 1:
            v, i = data[i:i + 8], i + 8
        elif wire == 2:
            n, i = _varint(data, i)
            if i + n > len(data):
                raise ValueError("truncated")
            v, i = data[i:i + n], i + n
        elif wire == 5:
            v, i = data[i:i + 4], i + 4
        else:
            raise ValueError("wire type {}".format(wire))
        yield num, wire, v


def first(data, num, wire=2):
    for n, w, v in fields(data):
        if n == num and w == wire:
            return v
    return None


def text_of(data, nums):
    for num in nums:
        v = first(data, num)
        if v:
            t = bytes(v).decode("utf-8", "replace").strip()
            if t:
                return t
    return ""


def step_time(step):
    meta = first(step, 5)
    stamp = first(meta, 1) if meta else None
    if not stamp:
        return None
    secs = first(stamp, 1, 0)
    return datetime.datetime.fromtimestamp(secs).isoformat() if secs else None


def add_step(turns, kind, step):
    if kind == USER_STEP:
        body = first(step, 19)
        if body:
            add(turns, "user", text_of(body, (2, 1)), step_time(step))
    elif kind == REPLY_STEP:
        body = first(step, 20)
        if body:
            add(turns, "reply", text_of(body, (1, 8)))


def turns_from_db(path):
    uri = "file:{}?mode=ro".format(path.replace("?", "%3f").replace("#", "%23"))
    con = sqlite3.connect(uri, uri=True, timeout=5)
    try:
        table = None
        for (name,) in con.execute("SELECT name FROM sqlite_master WHERE type='table'"):
            cols = {r[1] for r in con.execute('PRAGMA table_info("{}")'.format(name.replace('"', '""')))}
            if {"step_type", "step_payload"} <= cols:
                table = (name, "idx" if "idx" in cols else "rowid")
                break
        if not table:
            raise ValueError("no steps table")
        turns = []
        q = 'SELECT step_type, step_payload FROM "{}" ORDER BY "{}"'.format(table[0].replace('"', '""'), table[1])
        for kind, payload in con.execute(q):
            if isinstance(payload, (bytes, bytearray, memoryview)):
                add_step(turns, int(kind or 0), bytes(payload))
        return turns
    finally:
        con.close()


# MARK: - AES-256-GCM decryption for .pb (pure Python, no third-party packages)
# The key is the one Antigravity ships with (Codeium heritage); every exporter uses it.

PB_KEY = b"safeCodeiumworldKeYsecretBalloon"


def _aes_tables():
    sbox = [0] * 256
    p = q = 1
    while True:      # build the S-box from GF(2^8) inverses
        p = p ^ ((p << 1) & 0xFF) ^ (0x1B if p & 0x80 else 0)
        q ^= q << 1
        q ^= q << 2
        q ^= q << 4
        q &= 0xFF
        if q & 0x80:
            q ^= 0x09
        x = q ^ (((q << 1) | (q >> 7)) & 0xFF) ^ (((q << 2) | (q >> 6)) & 0xFF) \
            ^ (((q << 3) | (q >> 5)) & 0xFF) ^ (((q << 4) | (q >> 4)) & 0xFF)
        sbox[p] = x ^ 0x63
        if p == 1:
            break
    sbox[0] = 0x63

    def xt(b):
        return ((b << 1) ^ 0x1B) & 0xFF if b & 0x80 else b << 1

    t0 = [0] * 256
    for i, s in enumerate(sbox):
        s2 = xt(s)
        t0[i] = (s2 << 24) | (s << 16) | (s << 8) | (s2 ^ s)
    rot = lambda w, r: ((w >> r) | (w << (32 - r))) & 0xFFFFFFFF
    return sbox, t0, [rot(w, 8) for w in t0], [rot(w, 16) for w in t0], [rot(w, 24) for w in t0]


def _expand(key, sbox):
    w = [int.from_bytes(key[i:i + 4], "big") for i in range(0, 32, 4)]
    rcon = 1
    for i in range(8, 60):
        t = w[i - 1]
        if i % 8 == 0:
            t = ((t << 8) & 0xFFFFFFFF) | (t >> 24)
            t = (sbox[t >> 24] << 24) | (sbox[(t >> 16) & 255] << 16) | (sbox[(t >> 8) & 255] << 8) | sbox[t & 255]
            t ^= rcon << 24
            rcon = ((rcon << 1) ^ 0x1B) & 0xFF if rcon & 0x80 else rcon << 1
        elif i % 8 == 4:
            t = (sbox[t >> 24] << 24) | (sbox[(t >> 16) & 255] << 16) | (sbox[(t >> 8) & 255] << 8) | sbox[t & 255]
        w.append(w[i - 8] ^ t)
    return w


def aes_gcm_decrypt(key, blob):
    """Decrypt nonce(12) | ciphertext | tag(16). The tag is not checked: a wrong key or
    a changed format shows up as protobuf that does not parse."""
    if len(blob) < 28:
        raise ValueError("file too short")
    sbox, T0, T1, T2, T3 = _aes_tables()
    rk = _expand(key, sbox)
    nonce, data = blob[:12], blob[12:-16]
    n0, n1, n2 = (int.from_bytes(nonce[i:i + 4], "big") for i in (0, 4, 8))
    out = bytearray(len(data))
    for blk in range(0, len(data), 16):
        ctr = (blk // 16 + 2) & 0xFFFFFFFF     # GCM: counter 1 is J0, data starts at 2
        s0, s1, s2, s3 = n0 ^ rk[0], n1 ^ rk[1], n2 ^ rk[2], ctr ^ rk[3]
        k = 4
        for _ in range(13):
            s0, s1, s2, s3 = (
                T0[s0 >> 24] ^ T1[(s1 >> 16) & 255] ^ T2[(s2 >> 8) & 255] ^ T3[s3 & 255] ^ rk[k],
                T0[s1 >> 24] ^ T1[(s2 >> 16) & 255] ^ T2[(s3 >> 8) & 255] ^ T3[s0 & 255] ^ rk[k + 1],
                T0[s2 >> 24] ^ T1[(s3 >> 16) & 255] ^ T2[(s0 >> 8) & 255] ^ T3[s1 & 255] ^ rk[k + 2],
                T0[s3 >> 24] ^ T1[(s0 >> 16) & 255] ^ T2[(s1 >> 8) & 255] ^ T3[s2 & 255] ^ rk[k + 3])
            k += 4
        ks = b"".join(((sbox[a >> 24] << 24 | sbox[(b >> 16) & 255] << 16 | sbox[(c >> 8) & 255] << 8
                        | sbox[d & 255]) ^ rk[k + j]).to_bytes(4, "big")
                      for j, (a, b, c, d) in enumerate(((s0, s1, s2, s3), (s1, s2, s3, s0),
                                                        (s2, s3, s0, s1), (s3, s0, s1, s2))))
        chunk = data[blk:blk + 16]
        out[blk:blk + len(chunk)] = bytes(x ^ y for x, y in zip(chunk, ks))
    return bytes(out)


def turns_from_pb(path):
    with open(path, "rb") as f:
        plain = aes_gcm_decrypt(PB_KEY, f.read())
    turns = []
    for num, wire, step in fields(plain):
        if num == 2 and wire == 2:
            add_step(turns, first(step, 1, 0) or 0, step)
    return turns


READERS = {"jsonl": turns_from_jsonl, "db": turns_from_db, "pb": turns_from_pb}


def read_turns(conv, cheap=False):
    """Turns from the best source that has any. cheap=True skips big encrypted files (for the list)."""
    last_err = None
    for kind, path in conv["sources"]:
        if cheap and kind == "pb" and os.path.getsize(path) > 2 * 1024 * 1024:
            return None
        try:
            turns = READERS[kind](path)
        except Exception as e:      # noqa: BLE001 - a broken source just falls through to the next
            last_err = e
            continue
        if turns:
            return turns
    if last_err is not None and not cheap:
        raise last_err
    return []


def describe(conv, turns):
    title = annotation_title(conv["root"], conv["id"])
    if not title and turns:
        title = turns[0]["user"].strip().splitlines()[0][:40]
    done = [t for t in turns or [] if t["replies"]]
    return {"id": conv["id"], "title": title or MSG["untitled"], "surface": conv["surface"],
            "turns": len(done) if turns is not None else -1,
            "updated": datetime.datetime.fromtimestamp(conv["mtime"]).strftime("%m-%d %H:%M")}


def to_markdown(turns, title):
    lines = ["# " + title, ""]
    for i, t in enumerate(turns, 1):
        lines += ["## " + MSG["turn"].format(i=i), "", "### " + MSG["user"], "", t["user"], "",
                  "### Antigravity", "", "\n\n".join(t["replies"]) if t["replies"] else MSG["no_reply"], ""]
    return "\n".join(lines).rstrip() + "\n"


def emit(obj, as_json):
    if as_json:
        print(json.dumps(obj, ensure_ascii=False))
    else:
        print(obj.get("message") or json.dumps(obj, ensure_ascii=False, indent=1))
    return 0 if obj.get("ok") else 1


def main(argv=None, home=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("action")
    ap.add_argument("--session")
    ap.add_argument("--folder", default=os.path.expanduser(FOLDER))
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args(argv)

    convs = recent(home)
    if a.action == "list":
        items = []
        for c in convs:             # most are empty sessions: keep going until 8 have content
            try:
                info = describe(c, read_turns(c, cheap=True))
            except Exception:       # noqa: BLE001
                continue
            if info["turns"] != 0:
                items.append(info)
                if len(items) == 8:
                    break
        return emit({"ok": True, "status": "list", "sessions": items}, a.json)

    if not convs:
        return emit({"ok": False, "status": "no_session", "message": MSG["no_session"]}, a.json)
    conv = next((c for c in convs if c["id"] == a.session), None) if a.session else convs[0]
    if conv is None:
        return emit({"ok": False, "status": "not_found", "message": MSG["not_found"]}, a.json)
    try:
        turns = read_turns(conv)
    except Exception as e:          # noqa: BLE001
        return emit({"ok": False, "status": "unreadable", "message": MSG["unreadable"].format(err=e)}, a.json)
    info = describe(conv, turns)
    if a.action == "p":
        return emit({"ok": True, "status": "probe", **info}, a.json)
    every = a.action == "all"
    try:
        n = 0 if every else int(a.action)
        if not every and n < 1:
            raise ValueError
    except ValueError:
        return emit({"ok": False, "status": "bad_args", "message": MSG["bad_args"]}, a.json)
    if not turns:
        return emit({"ok": False, "status": "empty", "message": MSG["empty"]}, a.json)
    if not turns[-1]["replies"]:        # last message has no reply yet: still working
        turns = turns[:-1]
        if not turns:
            return emit({"ok": False, "status": "generating", "message": MSG["generating"]}, a.json)
    got = turns if every else turns[-n:]
    md = to_markdown(got, info["title"])
    os.makedirs(a.folder, exist_ok=True)
    stamp = datetime.datetime.now().strftime("%m.%d_%H.%M")
    base = os.path.join(a.folder, "{}_{}_Antigravity".format(stamp, file_tag(every, len(got))))
    out, k = base + ".md", 2
    while os.path.exists(out):
        out, k = "{}_{}.md".format(base, k), k + 1
    with open(out, "w", encoding="utf-8") as f:
        f.write(md)
    msg = (MSG["saved_all"].format(n=len(got)) if every else
           MSG["saved"].format(name=rounds_name(len(got))) + (MSG["only"].format(n=len(got)) if len(got) < n else ""))
    return emit({"ok": True, "status": "saved", "file": out, "rounds": len(got), "requested": n,
                 "markdown": md, "message": msg, **info}, a.json)


if __name__ == "__main__":
    sys.exit(main())
