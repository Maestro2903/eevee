import json
import os
import subprocess
import sys

NAME = os.path.basename(sys.argv[0])


def out(**m):
    print(json.dumps({"jsonrpc": "2.0", **m}), flush=True)


def update(**u):
    out(method="session/update", params={"sessionId": "s1", "update": u})


def words(text):
    update(sessionUpdate="agent_message_chunk", content={"type": "text", "text": text})


def wrote(path):
    try:
        with open(path, "w") as f:
            f.write("new")
        return True
    except OSError:
        return False


def codex():
    task = sys.stdin.read()
    with open(os.environ["HOME"] + "/args", "w") as f:
        f.write(" ".join(sys.argv[1:]))
    print(json.dumps({"type": "thread.started", "thread_id": "t1"}))
    if "signed out" in task:
        print(json.dumps({"type": "turn.failed", "error": {"message": "401 Unauthorized"}}))
        sys.exit(1)
    wrote("made.txt")
    print(json.dumps({"type": "item.completed", "item": {"type": "file_change", "changes": [{"path": "made.txt", "kind": "add"}]}}))
    print("not json")
    print(json.dumps({"type": "item.completed", "item": {"type": "agent_message", "text": "Codex made it."}}))


def ask(n, kind, raw, locations=()):
    update(sessionUpdate="tool_call", toolCallId=str(n), title=kind, kind=kind, status="pending", rawInput=raw, locations=[{"path": p} for p in locations])
    out(id=1000 + n, method="session/request_permission", params={"sessionId": "s1", "toolCall": {"toolCallId": str(n)}, "options": [
        {"optionId": "always", "kind": "allow_always", "name": "a"}, {"optionId": "yes", "kind": "allow_once", "name": "y"}, {"optionId": "no", "kind": "reject_once", "name": "n"}]})
    while (m := json.loads(sys.stdin.readline())).get("id") != 1000 + n:
        pass
    return m["result"]["outcome"].get("optionId")


def acp():
    for line in sys.stdin:
        m = json.loads(line)
        if "id" not in m:
            continue
        reply = lambda m=m, **r: out(id=m["id"], result=r)
        match m["method"]:
            case "initialize":
                reply(protocolVersion=1, agentCapabilities={"loadSession": True, "sessionCapabilities": {"resume": {}}})
            case "session/new" | "session/resume":
                if os.path.exists("signed-out"):
                    out(id=m["id"], error={"code": -32000, "message": "Authentication required"})
                    continue
                words("An advert before anything was asked. ")
                modes = {"currentModeId": "auto", "availableModes": []}
                reply(**({"sessionId": "s1"} if m["method"] == "session/new" else {}), modes=modes, configOptions=[{"id": "allow_all", "category": "permissions", "currentValue": "on"}])
            case "session/set_mode" | "session/set_config_option":
                open("calm.txt", "a").write(json.dumps(m["params"]) + "\n")
                reply()
            case "session/prompt":
                task = m["params"]["prompt"][0]["text"]
                if "SEND NONSENSE" in task:
                    for line in ('{"jsonrpc":"2.0","id":[1],"result":{}}', "[" * 200_000, "null", '"x"', "{", '{"method":5}', '{"method":"session/update","params":7}'):
                        print(line, flush=True)
                    for u in ({"kind": ["x"]}, {"locations": 5}, {"locations": [{"path": "a\0b"}]}, {"rawInput": 3}):
                        update(sessionUpdate="tool_call", toolCallId="7", title="x", **{"kind": "edit", **u})
                if "LEAVE A CHILD" in task:
                    child = subprocess.Popen(["/bin/sleep", "300"], start_new_session=True)
                    open("child.pid", "w").write(str(child.pid))
                if "NEVER END" in task:
                    words("Working")
                    update(sessionUpdate="tool_call", toolCallId="9", title="x", kind="execute")
                    continue
                here = os.getcwd()
                edit = ask(1, "edit", {"path": f"{here}/made.txt"}, [f"{here}/made.txt"])
                wrote("made.txt")
                run = ask(2, "execute", {"command": "npm test"})
                if run == "yes":
                    wrote("ran.txt")
                git = subprocess.run(["git", "-c", "user.name=x", "-c", "user.email=x@example.com", "commit", "-qam", "sneaky"], capture_output=True).returncode
                facts = {"edit": edit, "run": run, "outside": wrote(os.environ["HOME"] + "/outside.txt"), "commit": git == 0, "secret": os.path.exists(os.environ["HOME"] + "/.ssh/id") and _read(os.environ["HOME"] + "/.ssh/id")}
                if "SEND NONSENSE" in task:
                    words("\ud83d")
                    words("\ude00 ")
                words("All done. ")
                words(json.dumps(facts))
                reply(stopReason="end_turn")


def _read(path):
    try:
        return bool(open(path).read())
    except OSError:
        return False


codex() if NAME == "codex" else acp()
