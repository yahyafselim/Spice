"""Read-only HTML research. The model never receives network tools."""
import ipaddress
import json
import os
import re
import socket
import sys
import time
from concurrent.futures import ThreadPoolExecutor, wait
from html.parser import HTMLParser
from urllib.error import HTTPError, URLError
from urllib.parse import quote, unquote, urlencode, urlsplit, urlunsplit
from urllib.request import HTTPRedirectHandler, ProxyHandler, Request, build_opener

DOCS = {
    "docs.python.org": ("/",), "peps.python.org": ("/pep-",),
    "docs.pytest.org": ("/",), "developer.mozilla.org": ("/en-US/docs/Web/",),
    "nodejs.org": ("/api/", "/docs/"), "www.typescriptlang.org": ("/docs/",),
    "react.dev": ("/reference/", "/learn/"),
    "ml-explore.github.io": ("/mlx/build/html/",),
    "support.apple.com": ("/guide/shortcuts-mac/",),
    "docs.astral.sh": ("/uv/",), "huggingface.co": ("/docs/",),
    "developer.apple.com": ("/documentation/",), "www.sqlite.org": ("/",),
    "www.postgresql.org": ("/docs/",), "git-scm.com": ("/docs",),
    "go.dev": ("/doc/",), "doc.rust-lang.org": ("/",),
    "en.wikipedia.org": ("/wiki/",), "github.com": (),
}
REPOS = {
    ("swiftlang", "swift-format"), ("google", "styleguide"),
    ("swiftlang", "swift-book"), ("jundot", "omlx"), ("ggml-org", "llama.cpp"),
}
MODEL_CARDS = {"/Qwen/Qwen3.5-4B"}
SKIP = {"script", "style", "nav", "footer", "aside", "noscript", "form", "svg", "iframe", "template"}
VOID = {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"}
BLOCK = {"p", "pre", "li", "tr", "section", "div", "h1", "h2", "h3", "h4", "h5", "h6", "br", "blockquote", "figcaption", "caption", "dt", "dd", "table", "article"}


def allowed(raw):
    try:
        if len(raw) > 2300 or re.search(r"[\s\\\x00-\x1f]", raw):
            return None
        url = urlsplit(raw)
        host, path = url.hostname or "", unquote(url.path or "/")
        if (url.scheme != "https" or url.netloc.lower() != host or host not in DOCS
                or any(part in {".", ".."} for part in path.split("/"))
                or re.search(r"[\\%\x00-\x1f]", path)):
            return None
        if host == "github.com":
            parts = path.strip("/").split("/")
            if tuple(parts[:2]) not in REPOS or len(parts) > 2 and parts[2] not in {"blob", "tree"}:
                return None
        elif host == "huggingface.co" and path.rstrip("/") in MODEL_CARDS:
            pass
        elif not any(path.startswith(prefix) if prefix.endswith(("/", "-")) else
                     path == prefix or path.startswith(prefix + "/") for prefix in DOCS[host]):
            return None
        if host == "en.wikipedia.org" and (":" in path or path == "/wiki/"):
            return None
        return urlunsplit(("https", host, url.path or "/", "", ""))
    except (ValueError, TypeError):
        return None


def public_address(url):
    host = urlsplit(url).hostname
    addresses = socket.getaddrinfo(host, 443, type=socket.SOCK_STREAM)
    if not addresses or any(not ipaddress.ip_address(row[4][0]).is_global for row in addresses):
        raise ValueError("Blocked a private or reserved address.")


class Redirects(HTTPRedirectHandler):
    max_redirections = 4

    def __init__(self, accept):
        self.accept = accept

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        target = self.accept(newurl)
        if target is None:
            raise ValueError("Redirect left the approved source.")
        return super().redirect_request(req, fp, code, msg, headers, target)


class Page(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.stack = []
        self.title = []
        self.primary = []
        self.body = []
        self.links = []
        self.link = None

    def emit(self, text, main):
        self.body.append(text)
        if main:
            self.primary.append(text)

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        parent_hidden = bool(self.stack and self.stack[-1][1])
        role = attrs.get("role")
        classes = set((attrs.get("class") or "").lower().split())
        noise = {"cookie-banner", "breadcrumb", "breadcrumbs", "social-share", "advertisement",
                 "sidebar", "toc", "edit-page", "copy-button", "pagination"}
        hidden = (parent_hidden or tag in SKIP or "hidden" in attrs or attrs.get("aria-hidden") == "true"
                  or role in {"navigation", "banner", "contentinfo", "search", "dialog"}
                  or bool(classes & noise)
                  or re.search(r"(display:none|visibility:hidden)", re.sub(r"\s+", "", attrs.get("style") or "").lower()) is not None)
        in_main = tag in {"main", "article"} or role == "main" or bool(self.stack and self.stack[-1][2])
        in_results = (attrs.get("id") == "urls" or "result" in classes
                      or bool(self.stack and self.stack[-1][3]))
        if not hidden:
            if tag in BLOCK:
                self.emit("\n", in_main)
            if tag in {"td", "th"}:
                self.emit(" | ", in_main)
            elif tag == "li":
                self.emit("- ", in_main)
            elif tag in {"h1", "h2", "h3", "h4", "h5", "h6"}:
                self.emit("#" * int(tag[1]) + " ", in_main)
            elif tag == "pre":
                self.emit("```\n", in_main)
        if tag not in VOID:
            self.stack.append((tag, hidden, in_main, in_results))
        if tag == "a" and not hidden and in_results and attrs.get("href"):
            self.link = (attrs["href"], [])

    def handle_endtag(self, tag):
        for index in range(len(self.stack) - 1, -1, -1):
            if self.stack[index][0] == tag:
                _, hidden, main, _ = self.stack[index]
                if not hidden and tag in BLOCK:
                    self.emit("\n```\n" if tag == "pre" else "\n", main)
                del self.stack[index:]
                break
        if tag == "a" and self.link:
            url, title = self.link
            self.links.append((url, " ".join("".join(title).split())))
            self.link = None

    def handle_data(self, data):
        if not self.stack:
            return
        tag, hidden, in_main, _ = self.stack[-1]
        if hidden:
            return
        if tag == "title":
            self.title.append(data)
        elif in_main or any(frame[0] == "body" for frame in self.stack):
            self.body.append(data)
            if in_main:
                self.primary.append(data)
        if self.link:
            self.link[1].append(data)

    def text(self):
        primary = "".join(self.primary)
        text = primary if primary.strip() else "".join(self.body)
        lines = []
        code = False
        for line in text.splitlines():
            if line.strip() == "```":
                code = not code
                lines.append("```")
            elif code:
                lines.append(line.rstrip())
            elif line.strip():
                lines.append(" ".join(line.split()))
        return "\n".join(lines).strip()


def page_request(url, accept, contact="", local=False, data=None):
    def policy(value):
        accepted = accept(value)
        if accepted and not local and urlsplit(accepted).hostname != urlsplit(url).hostname:
            return None
        if accepted and not local:
            if urlsplit(accepted).hostname == "en.wikipedia.org" and not contact:
                raise ValueError("Wikipedia requires a Wikimedia user handle in Research settings.")
            public_address(accepted)
        return accepted

    if policy(url) is None:
        raise ValueError("URL is outside the approved sources.")
    agent = "SpiceStudioResearch/0.4 (read-only personal research"
    if contact and not local and urlsplit(url).hostname == "en.wikipedia.org":
        agent += f"; wikipedia:en; User:{contact}"
    agent += ")"
    request = Request(url, data=data, headers={"User-Agent": agent, "Accept": "text/html"})
    opener = build_opener(ProxyHandler({}), Redirects(policy))
    with opener.open(request, timeout=10) as response:
        if response.headers.get_content_type() not in {"text/html", "application/xhtml+xml"}:
            raise ValueError("Source did not return an HTML page.")
        body = response.read(2_000_001)
        if len(body) > 2_000_000:
            raise ValueError("HTML exceeded the page size limit.")
        parser = Page()
        parser.feed(body.decode(response.headers.get_content_charset() or "utf-8", errors="replace"))
        parser.close()
        return response.geturl(), parser


def wikipedia_extracts(contact, *, search=None, title=None):
    if not contact:
        raise ValueError("Enter your Wikimedia username in Research settings to use Wikipedia.")
    endpoint = "https://en.wikipedia.org/w/api.php"
    fields = {
        "action": "query", "format": "json", "formatversion": 2, "prop": "extracts",
        "exintro": 1, "explaintext": 1, "exchars": 4000, "exlimit": 4, "redirects": 1,
    }
    if search is not None:
        fields.update(generator="search", gsrsearch=search, gsrnamespace=0, gsrlimit=4)
    else:
        fields["titles"] = title
    url = endpoint + "?" + urlencode(fields)
    public_address(url)
    agent = f"SpiceStudioResearch/0.4 (wikipedia:en; User:{quote(contact, safe=' ')})"
    request = Request(url, headers={"User-Agent": agent, "Accept": "application/json"})
    opener = build_opener(ProxyHandler({}), Redirects(lambda _: None))
    try:
        with opener.open(request, timeout=10) as response:
            body = response.read(100_001)
            if response.headers.get_content_type() != "application/json" or len(body) > 100_000:
                raise ValueError("Wikipedia returned an unexpected API response.")
            payload = json.loads(body)
    except HTTPError as error:
        raise ValueError(f"Wikipedia API returned HTTP {error.code}.") from None
    except OSError:
        raise ValueError("Could not reach the Wikipedia API.") from None
    if "error" in payload:
        raise ValueError("Wikipedia could not process the article lookup.")

    pages = []
    for page in sorted(payload.get("query", {}).get("pages", []), key=lambda row: row.get("index", 0)):
        title = page.get("title", "")
        text = (page.get("extract") or "").strip()
        article = allowed("https://en.wikipedia.org/wiki/" + quote(title.replace(" ", "_"), safe="/"))
        if page.get("ns") == 0 and article and len(text) >= 120:
            pages.append({"url": article, "title": title[:200], "text": text[:4000]})
    if not pages:
        raise ValueError("Wikipedia returned no readable English article excerpts.")
    return pages


def discover(query, port):
    origin = f"http://127.0.0.1:{port}"
    fields = urlencode({"q": query, "format": "html", "categories": "general"})
    def local_only(value):
        parsed = urlsplit(value)
        return value if f"{parsed.scheme}://{parsed.netloc}" == origin and parsed.path in {"/", "/search"} else None
    try:
        _, homepage = page_request(origin + "/", local_only, local=True)
        if "searxng" not in ("".join(homepage.title) + homepage.text()).casefold():
            raise ValueError("Loopback service did not identify as SearXNG.")
        _, page = page_request(origin + "/search", local_only, local=True, data=fields.encode())
    except (URLError, ValueError, OSError):
        raise ValueError(f"SearXNG did not return an HTML search page on 127.0.0.1:{port}. Check its port or supply approved source URLs.") from None
    return [(url, title) for raw, title in page.links if (url := allowed(raw))]


def research(query, port, contact):
    if query.casefold().startswith("wikipedia:"):
        topic = query.split(":", 1)[1].strip()
        if not topic:
            raise ValueError("Enter a topic after wikipedia:.")
        return {"pages": wikipedia_extracts(contact, search=topic), "errors": []}
    raw_urls = query.split()
    if any(value.startswith(("https://", "http://")) for value in raw_urls):
        if not all(allowed(value) for value in raw_urls):
            raise ValueError("One or more URLs are outside the approved sources. Use only approved public HTTPS links.")
        results = [(allowed(value), "") for value in raw_urls]
    else:
        results = discover(query, port)
    results = list(dict(results).items())[:8]
    if not results:
        raise ValueError("No approved sources appeared in the search results. Try adding a site filter or paste an approved URL.")
    def fetch(result):
        url, title = result
        try:
            if urlsplit(url).hostname == "en.wikipedia.org":
                article_title = unquote(urlsplit(url).path.removeprefix("/wiki/"))
                # The titles parameter uses a pipe to separate multiple titles.
                if "|" in article_title:
                    raise ValueError("Use one Wikipedia article title per URL.")
                return wikipedia_extracts(contact, title=article_title)[0], None
            final, page = page_request(url, allowed, contact)
            text = page.text()
            if len(text) < 120:
                raise ValueError("Not enough readable article text.")
            return {"url": final, "title": "".join(page.title).strip()[:200] or title or url,
                    "text": text.encode("utf-8")[:16000].decode("utf-8", errors="ignore")}, None
        except HTTPError as exc:
            return None, f"{urlsplit(url).hostname}: HTTP {exc.code}"
        except (ValueError, OSError, LookupError) as exc:
            message = str(exc) if isinstance(exc, ValueError) else "could not load the page"
            return None, f"{urlsplit(url).hostname}: {message[:160]}"

    pages, errors = [], []
    pool = ThreadPoolExecutor(max_workers=4)
    try:
        deadline = time.monotonic() + 18
        for start in range(0, len(results), 4):
            remaining = deadline - time.monotonic()
            if remaining <= 0 or len(pages) >= 4:
                break
            batch = results[start:start + 4]
            futures = [pool.submit(fetch, result) for result in batch]
            done, _ = wait(futures, timeout=remaining)
            for (url, _), future in zip(batch, futures):
                if future not in done:
                    errors.append(f"{urlsplit(url).hostname}: source retrieval timed out")
                    continue
                page, error = future.result()
                if error:
                    errors.append(error)
                elif not any(item["url"] == page["url"] for item in pages):
                    pages.append(page)
                if len(pages) == 4:
                    break
    finally:
        pool.shutdown(wait=False, cancel_futures=True)
    return {"pages": pages, "errors": list(dict.fromkeys(errors))[:4]}


def main():
    payload = json.load(sys.stdin)
    query, port, contact = payload["query"].strip(), int(payload["port"]), payload.get("contact", "").strip()
    if not 1 <= port <= 65535 or not query or len(query) > 1900:
        raise ValueError("Enter a public search phrase or approved URLs and a valid local port.")
    if contact and not re.fullmatch(r"[\w .-]{1,60}", contact):
        raise ValueError("Enter a valid Wikimedia user handle or leave it blank.")
    return research(query, port, contact)


if __name__ == "__main__":
    try:
        print(json.dumps(main(), ensure_ascii=False), flush=True)
    except (ValueError, OSError, KeyError) as error:
        print(json.dumps({"error": str(error)}), flush=True)
    # End any source reads still running after the retrieval deadline.
    os._exit(0)
