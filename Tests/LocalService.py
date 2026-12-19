"""仅绑定本地回环端口，验证请求格式，不记录头或原文。"""
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
import subprocess
import threading


class LocalTranslator(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        if self.path != "/v1/chat/completions":
            self.send_error(404)
            return
        if not self.headers.get("Authorization", "").startswith("Bearer "):
            self.send_error(401)
            return
        doc = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if set(doc) != {"model", "messages", "stream"} or doc["model"] != "local-model" or doc["stream"]:
            self.send_error(400)
            return
        instruction, text = doc["messages"]
        if text["content"] == "Redirect":
            self.send_response(307)
            self.send_header("Location", "/unexpected")
            self.end_headers()
            return
        if text != {"role": "user", "content": "Good morning."} or "简体中文" not in instruction["content"]:
            self.send_error(400)
            return
        data = json.dumps({"choices": [{"message": {"content": "早上好。"}}]}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


if __name__ == "__main__":
    with HTTPServer(("127.0.0.1", 0), LocalTranslator) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        env = dict(os.environ, QJ_TEST_PORT=str(server.server_port))
        try:
            raise SystemExit(subprocess.call([".build/Tests", "--integration"], env=env))
        finally:
            server.shutdown()
