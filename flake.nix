{
  description = "A flake that provides tools needed to hack on replit-py";

  inputs.nixpkgs.url = "github:nixos/nixpkgs";

  outputs = { self, nixpkgs }: let
    mkPkgs = system: import nixpkgs {
      inherit system;
    };

    mkPythonPackages = pkgs: let
      ps = pkgs.python312Packages;

      pyseto = ps.buildPythonPackage rec {
        pname = "pyseto";
        version = "1.8.3";
        format = "wheel";
        src = pkgs.fetchPypi {
          inherit pname version format;
          dist = "py3";
          python = "py3";
          sha256 = "ed2d0ce7eca954528b0ea843dd1d3cf817e85f199ab826bcb2a82360bc09a672";
        };
        dependencies = with ps; [
          argon2-cffi
          cryptography
          iso8601
          pycryptodomex
        ];
        doCheck = false;
      };

      darglint = ps.buildPythonPackage rec {
        pname = "darglint";
        version = "1.8.1";
        format = "wheel";
        src = pkgs.fetchPypi {
          inherit pname version format;
          dist = "py3";
          python = "py3";
          sha256 = "5ae11c259c17b0701618a20c3da343a3eb98b3bc4b5a83d31cdd94f5ebdced8d";
        };
        doCheck = false;
      };

      flake8-annotations = ps.buildPythonPackage rec {
        pname = "flake8-annotations";
        version = "3.1.1";
        format = "wheel";
        src = pkgs.fetchPypi {
          pname = "flake8_annotations";
          inherit version format;
          dist = "py3";
          python = "py3";
          sha256 = "102935bdcbfa714759a152aeb07b14aee343fc0b6f7c55ad16968ce3e0e91a8a";
        };
        dependencies = with ps; [
          attrs
          flake8
        ];
        doCheck = false;
      };

      flake8-bandit = ps.buildPythonPackage rec {
        pname = "flake8-bandit";
        version = "4.1.1";
        format = "wheel";
        src = pkgs.fetchPypi {
          pname = "flake8_bandit";
          inherit version format;
          dist = "py3";
          python = "py3";
          sha256 = "4c8a53eb48f23d4ef1e59293657181a3c989d0077c9952717e98a0eace43e06d";
        };
        dependencies = with ps; [
          bandit
          flake8
        ];
        doCheck = false;
      };

      flake8-black = ps.buildPythonPackage rec {
        pname = "flake8-black";
        version = "0.3.6";
        format = "wheel";
        src = pkgs.fetchPypi {
          pname = "flake8_black";
          inherit version format;
          dist = "py3";
          python = "py3";
          sha256 = "fe8ea2eca98d8a504f22040d9117347f6b367458366952862ac3586e7d4eeaca";
        };
        dependencies = with ps; [
          black
          flake8
        ];
        doCheck = false;
      };

      runtimeDeps = with ps; [
        typing-extensions
        flask
        jinja2
        werkzeug
        aiohttp
        requests
        pyseto
        cryptography
        protobuf4
        urllib3
        aiohttp-retry
      ];
    in {
      lintEnv = pkgs.python312.withPackages (p: with p; [
        flake8
        darglint
        flake8-bandit
        flake8-bugbear
        black
        flake8-black
        flake8-import-order
        flake8-annotations
        flake8-docstrings
        setuptools
      ]);

      typecheckEnv = pkgs.python312.withPackages (p: runtimeDeps ++ (with p; [
        mypy
        types-requests
      ]));

      testEnv = pkgs.python312.withPackages (p: runtimeDeps ++ (with p; [
        coverage
      ]));
    };

    mkChecks = system: let
      pkgs = mkPkgs system;
      envs = mkPythonPackages pkgs;

      runUnittests = pkgs.writeText "run-unittests.py" ''
        from email.parser import BytesParser
        from email.policy import default as default_policy
        from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
        import os
        import subprocess
        import sys
        import threading
        import urllib.parse


        def make_handler(store):
            lock = threading.Lock()

            class Handler(BaseHTTPRequestHandler):
                def log_message(self, format, *args):
                    pass

                def _send(self, status, body=b""):
                    self.send_response(status)
                    self.send_header("Content-Length", str(len(body)))
                    self.end_headers()
                    if body:
                        self.wfile.write(body)

                def do_GET(self):
                    parsed = urllib.parse.urlsplit(self.path)
                    if parsed.path in ("", "/"):
                        qs = urllib.parse.parse_qs(parsed.query, keep_blank_values=True)
                        prefix = qs.get("prefix", [""])[0]
                        encode = qs.get("encode", [""])[0].lower() == "true"
                        with lock:
                            keys = [k for k in store if k.startswith(prefix)]
                        if encode:
                            keys = [urllib.parse.quote(k, safe="") for k in keys]
                        self._send(200, "\n".join(keys).encode("utf-8"))
                        return

                    key = urllib.parse.unquote(parsed.path[1:])
                    with lock:
                        if key not in store:
                            self._send(404)
                            return
                        val = store[key]
                    self._send(200, val.encode("utf-8"))

                def do_POST(self):
                    length = int(self.headers.get("Content-Length", "0"))
                    body = self.rfile.read(length).decode("utf-8")
                    pairs = urllib.parse.parse_qsl(body, keep_blank_values=True)
                    with lock:
                        for k, v in pairs:
                            store[k] = v
                    self._send(200)

                def do_DELETE(self):
                    length = int(self.headers.get("Content-Length", "0"))
                    body = self.rfile.read(length)
                    content_type = self.headers.get("Content-Type", "")
                    header = f"Content-Type: {content_type}\r\n\r\n".encode("utf-8")
                    msg = BytesParser(policy=default_policy).parsebytes(header + body)
                    key = None
                    for part in msg.iter_parts():
                        if part.get_param("name", header="content-disposition") == "key":
                            key = part.get_payload(decode=True).decode("utf-8")
                            break
                    with lock:
                        if key is None or key not in store:
                            self._send(404)
                            return
                        del store[key]
                    self._send(204)

            return Handler


        def main():
            server = ThreadingHTTPServer(("127.0.0.1", 0), make_handler({}))
            port = server.server_address[1]
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                env = os.environ.copy()
                env["REPLIT_DB_URL"] = f"http://127.0.0.1:{port}"
                env["PYTHONPATH"] = "src" + (
                    ":" + env["PYTHONPATH"] if env.get("PYTHONPATH") else ""
                )
                subprocess.run(
                    [sys.executable, "-m", "coverage", "run", "-m", "unittest"],
                    env=env,
                    check=True,
                )
                subprocess.run(
                    [sys.executable, "-m", "coverage", "report", "-m", "--include=src/*"],
                    env=env,
                    check=True,
                )
            finally:
                server.shutdown()
                server.server_close()


        if __name__ == "__main__":
            main()
      '';
    in {
      flake8 = pkgs.runCommand "replit-py-flake8" {
        nativeBuildInputs = [ envs.lintEnv ];
      } ''
        cp -r ${self} src
        chmod -R u+w src
        cd src
        flake8
        touch $out
      '';

      mypy = pkgs.runCommand "replit-py-mypy" {
        nativeBuildInputs = [ envs.typecheckEnv ];
      } ''
        cp -r ${self} src
        chmod -R u+w src
        cd src
        bash -c '! mypy src/replit | grep database.py'
        touch $out
      '';

      unittest = pkgs.runCommand "replit-py-unittest" {
        nativeBuildInputs = [ envs.testEnv ];
      } ''
        cp -r ${self} src
        chmod -R u+w src
        cd src
        python3 ${runUnittests}
        touch $out
      '';
    };

    mkDevShell = system:
    let
      pkgs = mkPkgs system;
    in
    pkgs.mkShell {
      packages = [
        pkgs.python312
        pkgs.poetry
        pkgs.uv
      ];
    };
  in
  {
    devShells.aarch64-darwin.default = mkDevShell "aarch64-darwin";
    devShells.x86_64-linux.default = mkDevShell "x86_64-linux";
    checks.aarch64-darwin = mkChecks "aarch64-darwin";
    checks.x86_64-linux = mkChecks "x86_64-linux";
  };
}
