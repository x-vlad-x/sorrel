#!/usr/bin/env python3
"""uidrv.py — tiny Marionette driver for tools/ui/ui.sh (chrome/content JS, navigation)."""
import argparse
import json
import sys

from marionette_driver.marionette import Marionette


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=12829)
    ap.add_argument("cmd", choices=["js", "jsf", "cjs", "nav"])
    ap.add_argument("arg")
    a = ap.parse_args()
    c = Marionette(host="127.0.0.1", port=a.port, socket_timeout=120)
    c.start_session()
    try:
        if a.cmd in ("js", "jsf"):
            code = open(a.arg).read() if a.cmd == "jsf" else a.arg
            c.set_context(c.CONTEXT_CHROME)
            # async wrapper: the snippet may use await and must `return` its result
            r = c.execute_async_script(
                "const done = arguments[arguments.length - 1];"
                "(async () => {" + code + "\n})().then(v => done({ok: v}), e => done({error: String(e), stack: e && e.stack}));",
                sandbox="system", new_sandbox=False, script_timeout=120000)
            print(json.dumps(r, indent=1, default=str, ensure_ascii=False))
            if isinstance(r, dict) and "error" in r:
                sys.exit(1)
        elif a.cmd == "cjs":
            c.set_context(c.CONTEXT_CONTENT)
            print(json.dumps(c.execute_script(a.arg, sandbox="default", script_timeout=60000),
                             indent=1, default=str, ensure_ascii=False))
        elif a.cmd == "nav":
            c.set_context(c.CONTEXT_CONTENT)
            c.navigate(a.arg)
            print("ok")
    finally:
        try:
            c.delete_session()
        except Exception:
            pass


if __name__ == "__main__":
    main()
