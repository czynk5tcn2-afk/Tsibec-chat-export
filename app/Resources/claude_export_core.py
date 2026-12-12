#!/usr/bin/env python3
"""Claude Export core: export the last N turns from local Claude Code transcripts
(~/.claude/projects/*/<session-id>.jsonl) to Markdown.
One turn = one user message + all Claude replies to it.

Usage:
  claude_export_core.py list [--json]
  claude_export_core.py N [--session id] [--folder dir] [--json]
  claude_export_core.py p [--session id] [--json]
"""
import argparse, datetime, glob, json, os, re, sys

PROJECTS = os.path.expanduser("~/.claude/projects")


def rounds_name(n):
    return "1 turn" if n == 1 else f"{n} turns"


def load(path):
    rows = []
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            try:
                rows.append(json.loads(line))
            except ValueError:
                pass
    return rows


def session_title(rows):
    title = None
    for d in rows:
        if d.get("type") == "custom-title" and d.get("customTitle"):
            title = d["customTitle"]
        elif d.get("type") == "summary" and d.get("summary") and not title:
            title = d["summary"]
    return title


def active_chain(rows):
    """Walk backwards from the last message along parentUuid to isolate the active branch."""
    linked = [d for d in rows if d.get("uuid")]
    msgs = [d for d in linked if d.get("type") in ("user", "assistant")]
    if not msgs:
        return []
    by_id = {d["uuid"]: d for d in linked}
    chain, cur, seen = [], msgs[-1], set()
    while cur and cur["uuid"] not in seen:
        seen.add(cur["uuid"])
        chain.append(cur)
        cur = by_id.get(cur.get("parentUuid") or cur.get("logicalParentUuid"))
    chain.reverse()
    return [d for d in chain if d.get("type") in ("user", "assistant")]


REMINDER = re.compile(r"<system-reminder>.*?</system-reminder>", re.S)
SKIP_PREFIX = ("<local-command-", "<command-name>", "<command-message>", "[Request interrupted",
               "<bash-input>", "<bash-stdout>", "<bash-stderr>", "Caveat:")


def user_text(d):
    """Return clean user prompt text, or None for tool results, meta, and slash commands."""
    if d.get("isMeta") or d.get("isSidechain") or d.get("isCompactSummary"):
        return None
    c = d.get("message", {}).get("content")
    parts = []
    if isinstance(c, str):
        parts.append(c)
    elif isinstance(c, list):
        if any(x.get("type") == "tool_result" for x in c):
            return None
        for x in c:
            if x.get("type") == "text":
                parts.append(x.get("text", ""))
            elif x.get("type") == "image":
                parts.append("[Image]")
    text = REMINDER.sub("", "\n\n".join(parts)).strip()
    if not text or text.startswith(SKIP_PREFIX):
        return None
    return text


def assistant_text(d):
    if d.get("isSidechain"):
        return ""
    c = d.get("message", {}).get("content")
    if isinstance(c, str):
        return c.strip()
    return "\n\n".join(x.get("text", "").strip() for x in c or [] if x.get("type") == "text" and x.get("text", "").strip())


def turns_of(rows):
    turns = []
    for d in active_chain(rows):
        if d.get("type") == "user":
            t = user_text(d)
            if t is not None:
                turns.append({"user": t, "replies": [], "time": d.get("timestamp")})
        elif turns:
            t = assistant_text(d)
            if t:
                turns[-1]["replies"].append(t)
    return turns


def sessions():
    out = []
    for p in glob.glob(os.path.join(PROJECTS, "*", "*.jsonl")):
        try:
            out.append((os.path.getmtime(p), p))
        except OSError:
            pass
    out.sort(reverse=True)
    return [p for _, p in out]


def describe(path, rows=None):
    rows = rows if rows is not None else load(path)
    sid = os.path.splitext(os.path.basename(path))[0]
    turns = turns_of(rows)
    title = session_title(rows) or (turns[-1]["user"][:30] if turns else "(Empty session)")
    return {"id": sid, "title": title, "turns": len(turns),
            "updated": datetime.datetime.fromtimestamp(os.path.getmtime(path)).strftime("%m-%d %H:%M"),
            "path": path}


def find_session(sid):
    for p in sessions():
        if sid is None or os.path.basename(p) == sid + ".jsonl":
            return p
    return None


def to_markdown(turns, title):
    lines = [f"# {title}", ""]
    for i, t in enumerate(turns, 1):
        lines += [f"## Turn {i}", "", "### User", "", t["user"], "", "### Claude", "",
                  "\n\n".join(t["replies"]) if t["replies"] else "(No text reply)", ""]
    return "\n".join(lines).rstrip() + "\n"


def emit(obj, as_json):
    if as_json:
        print(json.dumps(obj, ensure_ascii=False))
    else:
        print(obj.get("message") or json.dumps(obj, ensure_ascii=False, indent=1))
    return 0 if obj.get("ok") else 1


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("action")
    ap.add_argument("--session")
    ap.add_argument("--folder", default=os.path.expanduser("~/Documents/Claude-Exports"))
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args()

    if a.action == "list":
        items = [describe(p) for p in sessions()[:8]]
        return emit({"ok": True, "status": "list", "sessions": [i for i in items if i["turns"]]}, a.json)

    path = find_session(a.session)
    if not path:
        return emit({"ok": False, "status": "no_session", "message": "No Claude Code transcripts found."}, a.json)
    rows = load(path)
    info = describe(path, rows)
    turns = turns_of(rows)
    if a.action == "p":
        return emit({"ok": True, "status": "probe", **info}, a.json)
    every = a.action == "all"
    try:
        n = 0 if every else int(a.action)
        assert every or n >= 1
    except (ValueError, AssertionError):
        return emit({"ok": False, "status": "bad_args", "message": "Turn count must be a positive integer or 'all'."}, a.json)
    if not turns:
        return emit({"ok": False, "status": "empty", "message": "This session has no complete turns yet."}, a.json)
    if not turns[-1]["replies"]:
        turns = turns[:-1]
        if not turns:
            return emit({"ok": False, "status": "generating", "message": "Claude is still replying. Wait until it finishes."}, a.json)
    got = turns if every else turns[-n:]
    md = to_markdown(got, info["title"])
    os.makedirs(a.folder, exist_ok=True)
    stamp = datetime.datetime.now().strftime("%m.%d_%H.%M")
    tag = f"All{len(got)}" if every else f"Last{len(got)}"
    name = f"{stamp}_{tag}_Claude.md"
    out = os.path.join(a.folder, name)
    with open(out, "w", encoding="utf-8") as f:
        f.write(md)
    msg = (f"Exported all {len(got)} turns" if every else
           f"Exported {rounds_name(len(got))}" + (f" (session has only {len(got)})" if len(got) < n else ""))
    return emit({"ok": True, "status": "saved", "file": out, "rounds": len(got), "requested": n,
                 "markdown": md, "message": msg, **info}, a.json)


if __name__ == "__main__":
    sys.exit(main())
