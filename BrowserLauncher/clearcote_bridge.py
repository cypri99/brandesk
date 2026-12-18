import argparse
import base64
import json
import os
from pathlib import Path
import select
import signal
import socket
import socketserver
import ssl
import subprocess
import sys
import threading
import urllib.parse
import urllib.request

for proxy_variable in ("HTTP_PROXY", "HTTPS_PROXY", "http_proxy", "https_proxy"):
    os.environ.pop(proxy_variable, None)

os.environ.setdefault("CLEARCOTE_GEOIP_TIMEOUT_SECONDS", "6")
os.environ.setdefault("CLEARCOTE_NO_WARN", "1")
os.environ.setdefault(
    "CLEARCOTE_PROFILE_SOURCE",
    str(Path.home() / ".clearcote" / "profiles" / "library"),
)
try:
    import certifi
    os.environ.setdefault("SSL_CERT_FILE", certifi.where())
except ImportError:
    pass

RUNTIME_FILE = "clearcote-runtime.json"
ERROR_FILE = "clearcote-error.txt"
PROXY_FILE = "clearcote-proxy.json"
LOCATION_FILE = "clearcote-location.json"


def atomic_write(path, content):
    temporary = path.with_name(path.name + ".tmp")
    with open(temporary, "w", encoding="utf-8") as handle:
        handle.write(content)
        handle.flush()
        os.fsync(handle.fileno())
    os.chmod(temporary, 0o600)
    os.replace(temporary, path)


def read_proxy(path):
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
        return str(value.get("proxy") or "").strip()
    except (OSError, ValueError, AttributeError):
        return ""


def parse_upstream(value):
    value = value.strip()
    if not value:
        return None
    if "://" not in value:
        parts = value.split(":", 3)
        if len(parts) >= 3:
            value = "http://{}:{}@{}:{}".format(
                urllib.parse.quote(parts[2], safe=""),
                urllib.parse.quote(parts[3], safe=""),
                parts[0], parts[1],
            )
        else:
            value = "http://" + value
    parsed = urllib.parse.urlparse(value)
    if parsed.scheme not in ("http", "https") or not parsed.hostname or not parsed.port:
        raise ValueError("Proxy must be host:port, host:port:user:pass, or an HTTP proxy URL")
    return {
        "scheme": parsed.scheme,
        "host": parsed.hostname,
        "port": parsed.port,
        "username": urllib.parse.unquote(parsed.username or ""),
        "password": urllib.parse.unquote(parsed.password or ""),
    }


def receive_headers(sock):
    data = bytearray()
    while b"\r\n\r\n" not in data:
        chunk = sock.recv(16384)
        if not chunk:
            raise ConnectionError("Connection closed before headers arrived")
        data.extend(chunk)
        if len(data) > 131072:
            raise ConnectionError("Proxy headers are too large")
    return bytes(data)


def relay(first, second):
    sockets = (first, second)
    try:
        while True:
            readable, _, exceptional = select.select(sockets, (), sockets, 30)
            if exceptional or not readable:
                return
            for source in readable:
                destination = second if source is first else first
                data = source.recv(65536)
                if not data:
                    return
                destination.sendall(data)
    except OSError:
        return


class SwitchingProxy:
    def __init__(self, value):
        self._value = value
        self._upstream = parse_upstream(value)
        self._lock = threading.Lock()
        self._connections = set()
        self._closed = False
        proxy = self

        class Handler(socketserver.BaseRequestHandler):
            def handle(self):
                proxy.handle(self.request)

        class Server(socketserver.ThreadingTCPServer):
            daemon_threads = True
            allow_reuse_address = True

        self._server = Server(("127.0.0.1", 0), Handler)
        self.port = self._server.server_address[1]
        self.url = "http://127.0.0.1:{}".format(self.port)
        self._thread = threading.Thread(target=self._server.serve_forever, daemon=True)
        self._thread.start()

    def set(self, value):
        upstream = parse_upstream(value)
        with self._lock:
            self._value = value
            self._upstream = upstream
            connections = list(self._connections)
        for client, remote in connections:
            for sock in (client, remote):
                try:
                    sock.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass
                try:
                    sock.close()
                except OSError:
                    pass

    def open_remote(self, host, port, upstream):
        remote = socket.create_connection(
            ((upstream["host"], upstream["port"]) if upstream else (host, port)),
            timeout=25,
        )
        remote.settimeout(30)
        if upstream and upstream["scheme"] == "https":
            remote = ssl.create_default_context().wrap_socket(
                remote, server_hostname=upstream["host"],
            )
        return remote

    @staticmethod
    def authorization(upstream):
        if not upstream or not upstream["username"]:
            return ""
        credentials = "{}:{}".format(upstream["username"], upstream["password"])
        return "Proxy-Authorization: Basic {}\r\n".format(
            base64.b64encode(credentials.encode()).decode()
        )

    def handle(self, client):
        remote = None
        try:
            client.settimeout(30)
            request = receive_headers(client)
            first_line = request.split(b"\r\n", 1)[0].decode("latin-1")
            method, target, _version = first_line.split(" ", 2)
            with self._lock:
                if self._closed:
                    return
                upstream = self._upstream
            if method.upper() == "CONNECT":
                host, port_text = target.rsplit(":", 1)
                host = host.strip("[]")
                remote = self.open_remote(host, int(port_text), upstream)
                if upstream:
                    connect = (
                        "CONNECT {} HTTP/1.1\r\nHost: {}\r\n{}{}\r\n".format(
                            target, target, self.authorization(upstream), "Proxy-Connection: Keep-Alive\r\n",
                        )
                    ).encode("latin-1")
                    remote.sendall(connect)
                    response = receive_headers(remote)
                    if not response.startswith(b"HTTP/1.1 200") and not response.startswith(b"HTTP/1.0 200"):
                        client.sendall(response)
                        return
                client.sendall(b"HTTP/1.1 200 Connection Established\r\n\r\n")
            else:
                parsed = urllib.parse.urlsplit(target)
                host = parsed.hostname
                if not host:
                    raise ConnectionError("Only absolute HTTP proxy requests are supported")
                remote = self.open_remote(host, parsed.port or 80, upstream)
                if not upstream:
                    path = urllib.parse.urlunsplit(("", "", parsed.path or "/", parsed.query, ""))
                    request = request.replace(target.encode("latin-1"), path.encode("latin-1"), 1)
                elif upstream["username"]:
                    request = request.replace(
                        b"\r\n\r\n",
                        ("\r\n" + self.authorization(upstream) + "\r\n").encode("latin-1"),
                        1,
                    )
                request = request.replace(b"Connection: keep-alive", b"Connection: close")
                remote.sendall(request)
            with self._lock:
                if self._closed:
                    return
                self._connections.add((client, remote))
            client.settimeout(None)
            remote.settimeout(None)
            relay(client, remote)
        except (OSError, ValueError, ConnectionError):
            pass
        finally:
            if remote is not None:
                with self._lock:
                    self._connections.discard((client, remote))
                try:
                    remote.close()
                except OSError:
                    pass
            try:
                client.close()
            except OSError:
                pass

    def close(self):
        with self._lock:
            self._closed = True
        self._server.shutdown()
        self._server.server_close()
        self.set(self._value)


def distribution_key():
    key = os.environ.get("CLEARCOTE_LICENSE_KEY", "").strip()
    if key in ("cc_dist_", "KEY") or key.startswith("YOUR_"):
        key = ""
    if key or sys.platform != "darwin" or (Path.home() / ".clearcote" / "license.key").is_file():
        return key or None
    result = subprocess.run(
        [
            "/usr/bin/security", "find-generic-password",
            "-s", "rafflepy.clearcote.browser-check",
            "-a", "distribution", "-w",
        ],
        capture_output=True,
        text=True,
    )
    if result.returncode == 0:
        return result.stdout.strip() or None
    return None


def launch_options(directory, page, local_proxy, device="desktop"):
    options = {
        "user_data_dir": str(directory),
        "headless": False,
        "quiet": True,
        "version": os.environ.get("BRANDDESK_CLEARCOTE_VERSION", "latest"),
        "license_key": distribution_key(),
        "proxy": {"server": local_proxy},
        "args": [
            "--no-first-run",
            "--no-default-browser-check",
            "--disable-password-manager",
            "--disable-features=AutofillPaymentMethods,AutofillCreditCard,PasswordManager,PasswordGeneration",
            page,
        ],
    }
    if device == "android":
        options["platform"] = "android"
        options["fingerprint"] = "branddesk-" + directory.name.lower()
    else:
        options["profile"] = "auto"
        options["args"][:0] = ["--window-size=1280,900", "--force-device-scale-factor=1"]
    return options


def remove_own_runtime(path):
    try:
        runtime = json.loads(path.read_text(encoding="utf-8"))
        if runtime.get("helper_pid") == os.getpid():
            path.unlink(missing_ok=True)
    except (OSError, ValueError):
        pass


def request_json(url, proxy_url=None):
    proxies = {"http": proxy_url, "https": proxy_url} if proxy_url else {}
    opener = urllib.request.build_opener(urllib.request.ProxyHandler(proxies))
    with opener.open(url, timeout=12) as response:
        return json.loads(response.read(65536))


def query_location(proxy_url):
    try:
        identity = request_json("https://api.ipify.org?format=json", proxy_url)
        ip = identity.get("ip") or ""
        if not ip:
            raise ValueError("No proxy exit IP")
        data = request_json(
            "http://ip-api.com/json/{}?fields=status,countryCode,query,timezone".format(ip)
        )
        if data.get("status") != "success":
            raise ValueError("No proxy exit country")
        return {
            "country": data.get("countryCode") or "",
            "ip": ip,
            "timezone": data.get("timezone") or "",
        }
    except Exception:
        return {"error": "unavailable"}


def lookup_location(proxy_url, directory, generation, current_generation):
    location = query_location(proxy_url)
    if generation == current_generation():
        atomic_write(directory / LOCATION_FILE, json.dumps(location))


def run(directory, page, device="desktop"):
    try:
        from clearcote import GeoipError, serve
    except ImportError:
        atomic_write(
            directory / ERROR_FILE,
            "ClearCote 0.73.2 is not installed. Run the BrandDesk ClearCote setup first.",
        )
        return 1

    directory.mkdir(parents=True, exist_ok=True)
    runtime_path = directory / RUNTIME_FILE
    error_path = directory / ERROR_FILE
    proxy_path = directory / PROXY_FILE
    for path in (runtime_path, error_path):
        path.unlink(missing_ok=True)
    server = None
    switching_proxy = None
    stopping = threading.Event()

    def stop(_signum=None, _frame=None):
        stopping.set()

    signal.signal(signal.SIGINT, stop)
    signal.signal(signal.SIGTERM, stop)
    try:
        switching_proxy = SwitchingProxy(read_proxy(proxy_path))
        options = launch_options(directory, page, switching_proxy.url, device)
        try:
            server = serve(geoip=True, ready_timeout=120, **options)
        except GeoipError:
            location = query_location(switching_proxy.url)
            atomic_write(directory / LOCATION_FILE, json.dumps(location))
            if location.get("timezone"):
                options["timezone"] = location["timezone"]
            languages = {
                "FR": "fr-FR,fr;q=0.9", "GB": "en-GB,en;q=0.9",
                "DE": "de-DE,de;q=0.9", "ES": "es-ES,es;q=0.9",
                "IT": "it-IT,it;q=0.9", "CA": "en-CA,en;q=0.9",
            }
            options["accept_language"] = languages.get(
                location.get("country"), "en-US,en;q=0.9",
            )
            server = serve(geoip=False, ready_timeout=120, **options)
        runtime = {
            "format": 1,
            "browser_pid": server.pid,
            "helper_pid": os.getpid(),
            "port": server.port,
            "executable": server.process.args[0],
        }
        atomic_write(runtime_path, json.dumps(runtime))
        generation = 0
        current_proxy = read_proxy(proxy_path)

        def refresh_location():
            nonlocal generation
            generation += 1
            atomic_write(directory / LOCATION_FILE, "{}")
            threading.Thread(
                target=lookup_location,
                args=(switching_proxy.url, directory, generation, lambda: generation),
                daemon=True,
            ).start()

        refresh_location()
        while server.is_alive() and not stopping.wait(0.5):
            requested_proxy = read_proxy(proxy_path)
            if requested_proxy != current_proxy:
                try:
                    switching_proxy.set(requested_proxy)
                except ValueError:
                    atomic_write(directory / LOCATION_FILE, json.dumps({"error": "invalid proxy"}))
                    current_proxy = requested_proxy
                    continue
                current_proxy = requested_proxy
                refresh_location()
        return 0
    except Exception as exc:
        atomic_write(
            error_path,
            "ClearCote could not launch ({}). Check the installation, license, proxy and network.".format(
                type(exc).__name__
            ),
        )
        return 1
    finally:
        if server is not None:
            server.close()
        if switching_proxy is not None:
            switching_proxy.close()
        remove_own_runtime(runtime_path)


def main():
    parser = argparse.ArgumentParser(description="Run one persistent BrandDesk ClearCote browser.")
    parser.add_argument("directory", type=Path)
    parser.add_argument("page")
    parser.add_argument("device", choices=("desktop", "android"), nargs="?", default="desktop")
    args = parser.parse_args()
    return run(args.directory.resolve(), args.page, args.device)


if __name__ == "__main__":
    sys.exit(main())
