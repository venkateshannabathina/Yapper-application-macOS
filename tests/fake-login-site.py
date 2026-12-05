"""A stand-in for Yapper's website sign-in, for trying "login via browser" on this Mac.

Start it with `./dev.sh fake-site`. It speaks the same OAuth 2.0 + PKCE the real website
will (WEBSITE_LOGIN.md) on http://localhost:8787, with one test account and no passwords:
  GET  /oauth/authorize  the sign-in page; "Continue" sends the browser to yapper://auth/callback
  POST /oauth/token      swaps the one-time code (checked against the PKCE verifier) for tokens
  GET  /oauth/userinfo   who the access token belongs to
"""
import base64
import hashlib
import html
import json
import secrets
import sys
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8787
CLIENT_ID = "yapper-desktop-dev"
REDIRECT = "yapper://auth/callback"
USER = {"sub": "test-user-1", "email": "test@example.com", "name": "Test Yapper"}
codes = {}    # one-time code -> PKCE challenge and expiry
grants = {}   # access token or "refresh:<token>" -> user

PAGE = """<!doctype html><meta charset="utf-8"><title>Sign in to Yapper (test site)</title>
<style>
 body{{margin:0;height:100vh;display:grid;place-items:center;font:15px -apple-system,system-ui,sans-serif;background:linear-gradient(#5b93e0,#eaf1fb)}}
 main{{background:#fff;padding:34px 38px;border-radius:22px;box-shadow:0 12px 40px #1b3a6b33;text-align:center;max-width:320px}}
 h1{{font-size:22px;margin:0 0 6px}} p{{color:#555;margin:0 0 22px}}
 a{{display:block;padding:11px;border-radius:999px;text-decoration:none;margin-top:10px}}
 .go{{background:#1c1c1e;color:#fff}} .stop{{color:#666}} small{{display:block;margin-top:18px;color:#999}}
</style>
<main><h1>Sign in to Yapper</h1><p>Test site on this Mac. You'll continue as <b>{email}</b>.</p>
<a class="go" href="{back}">Continue</a><a class="stop" href="{cancel}">Cancel</a>
<small>Your browser will ask to open Yapper. Allow it.</small></main>"""


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def callback(**fields):
    return REDIRECT + "?" + urllib.parse.urlencode(fields)


class Site(BaseHTTPRequestHandler):
    def reply(self, status, body, kind="application/json"):
        data = (body if isinstance(body, str) else json.dumps(body)).encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        url = urllib.parse.urlsplit(self.path)
        q = dict(urllib.parse.parse_qsl(url.query))
        if url.path == "/oauth/authorize":
            if (q.get("client_id") != CLIENT_ID or q.get("redirect_uri") != REDIRECT or q.get("response_type") != "code"
                    or q.get("code_challenge_method") != "S256" or not q.get("code_challenge") or not q.get("state")):
                return self.reply(400, "<h1>That sign-in request is incomplete.</h1>", "text/html; charset=utf-8")
            code = secrets.token_urlsafe(24)
            codes[code] = {"challenge": q["code_challenge"], "expires": time.time() + 300}
            back = callback(code=code, state=q["state"])
            print("SIGN-IN READY " + back, flush=True)   # lets a script finish the sign-in without the browser
            page = PAGE.format(email=html.escape(USER["email"]), back=html.escape(back, quote=True),
                               cancel=html.escape(callback(error="access_denied", state=q["state"]), quote=True))
            return self.reply(200, page, "text/html; charset=utf-8")
        if url.path == "/oauth/userinfo":
            auth = self.headers.get("Authorization", "")
            user = grants.get(auth[len("Bearer "):]) if auth.startswith("Bearer ") else None
            return self.reply(200, user) if user else self.reply(401, {"error": "invalid_token"})
        self.reply(404, {"error": "not_found"})

    def do_POST(self):
        if urllib.parse.urlsplit(self.path).path != "/oauth/token":
            return self.reply(404, {"error": "not_found"})
        form = dict(urllib.parse.parse_qsl(self.rfile.read(int(self.headers.get("Content-Length", 0))).decode()))
        if form.get("client_id") != CLIENT_ID:
            return self.reply(401, {"error": "invalid_client"})
        grant = form.get("grant_type")
        if grant == "authorization_code":
            entry = codes.pop(form.get("code", ""), None)   # each code works once
            proof = b64url(hashlib.sha256(form.get("code_verifier", "").encode()).digest())
            if not entry or entry["expires"] < time.time() or form.get("redirect_uri") != REDIRECT or proof != entry["challenge"]:
                return self.reply(400, {"error": "invalid_grant"})
        elif grant == "refresh_token":
            if grants.get("refresh:" + form.get("refresh_token", "")) is None:
                return self.reply(400, {"error": "invalid_grant"})
        else:
            return self.reply(400, {"error": "unsupported_grant_type"})
        access, refresh = secrets.token_urlsafe(32), secrets.token_urlsafe(32)
        grants[access] = USER
        grants["refresh:" + refresh] = USER
        print("TOKENS ISSUED for " + grant, flush=True)
        self.reply(200, {"access_token": access, "token_type": "Bearer", "expires_in": 3600, "refresh_token": refresh})

    def log_message(self, fmt, *args):   # paths only: codes and tokens stay out of the log
        sys.stderr.write("  %s %s -> %s\n" % (self.command, self.path.split("?")[0], args[1] if len(args) > 1 else ""))


if __name__ == "__main__":
    print("Fake Yapper sign-in site on http://localhost:%d" % PORT, flush=True)
    ThreadingHTTPServer(("127.0.0.1", PORT), Site).serve_forever()
