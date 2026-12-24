"""Find where a site takes feedback, send reports there and follow them."""

import ipaddress
import json
import socket
from urllib.parse import urljoin, urlsplit

import httpx

from .report import Report, ReportTooLarge

MARKDOWN_TYPE, ZIP_TYPE = "text/markdown", "application/zip"


class Refused(Exception):
    """An answer other than success. The detail comes from the receiver, so don't trust it."""

    def __init__(self, status, detail=""):
        super().__init__(f"the receiver answered {status}" + (f": {detail!r}" if detail else ""))
        self.status, self.detail = status, detail


def _address(value):
    if not isinstance(value, str):
        raise ValueError("expected a web address")
    url = urlsplit(value if "://" in value else "https://" + value)
    if not url.hostname or url.username is not None or not (
        url.scheme == "https" or url.scheme == "http" and _loopback(url.hostname)
    ):
        raise ValueError("use an HTTPS address")
    return url


def _loopback(host):
    try:
        return ipaddress.ip_address(host).is_loopback
    except ValueError:
        return host == "localhost" or host.endswith(".localhost")


def _private(host):
    """Say whether a name leads into this computer's own network."""
    if _loopback(host):
        return True
    try:
        found = {item[4][0] for item in socket.getaddrinfo(host, None)}
    except OSError:
        return False  # A proxy may still know the name.
    return any(not ipaddress.ip_address(ip.partition("%")[0]).is_global for ip in found)


def _resolve(base, value):
    """Read an address from a receiver. A public one can't point into a private network."""
    if not isinstance(value, str):
        raise ValueError("expected a web address")
    start, url = urlsplit(base), _address(urljoin(base, value))
    if url.netloc != start.netloc and not _loopback(start.hostname) and _private(url.hostname):
        raise ValueError("the site points to a private address")
    return url.geturl()


class Client:
    """Talk to receivers. Pass an httpx.Client to add sign-in. Finding a site never uses it."""

    def __init__(self, http=None, *, transport=None):
        # Uploads can be slow, so only connecting is bounded.
        self.http = http or httpx.Client(transport=transport, timeout=httpx.Timeout(None, connect=30))
        self._transport = transport

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.http.close()

    def find(self, page):
        """Return a site's own description of where feedback goes, with checked addresses.

        Show its name, send address and visibility before sending.
        """
        url = _address(page)
        base = f"{url.scheme}://{url.netloc}/.well-known/ufb.json"
        with httpx.Client(transport=self._transport, timeout=15) as http, http.stream("GET", base) as response:
            if response.status_code != 200:
                raise Refused(response.status_code)
            data = b""
            for chunk in response.iter_bytes():
                data += chunk
                if len(data) > 32 << 10:
                    raise ValueError("the site's description is too long")
        site = json.loads(data)
        send = site.get("send") if isinstance(site, dict) else None
        if isinstance(send, dict) and send.get("url"):
            send["url"] = _resolve(base, send["url"])
        elif not isinstance(site, dict) or not site.get("email"):
            raise ValueError("the site doesn't say where to send feedback")
        else:
            site.pop("send", None)
        if site.get("visibility") not in ("public", "private"):
            site.pop("visibility", None)
        tracker = site.get("tracker")
        if isinstance(tracker, dict):
            for name in ("page", "reports"):
                if name in tracker:
                    tracker[name] = _resolve(base, tracker[name])
        else:
            site.pop("tracker", None)
        return site

    def send(self, site, report: Report):
        """Send a report the reporter has approved. Return the receiver's answer.

        The answer may hold ref, page and report. Its missing list has the files that
        still have to arrive. If the report is larger than the site accepts and the site
        allows it, the files follow the message. Sending the same report again is safe.
        """
        if "send" not in site:
            raise ValueError("this site only takes feedback by email")
        send = site["send"]
        accepts = send.get("accepts") or [MARKDOWN_TYPE, ZIP_TYPE]
        limit = send.get("maxBytes") or float("inf")
        if report.later and not send.get("later"):
            raise ValueError("this site can't wait for missing files")
        sending = report
        kind, body = self._encode(sending, accepts)
        if len(body) > limit and report.files and send.get("later"):
            sending = report.without_files()
            kind, body = self._encode(sending, accepts)
        if len(body) > limit:
            raise ReportTooLarge("this report is larger than the site accepts")
        response = self._request("POST", send["url"], kind, body)
        try:
            answer = response.json()
        except ValueError:
            answer = None  # The report is stored, whatever the answer says.
        answer = answer if isinstance(answer, dict) else {}
        for name in ("page", "report"):
            if name in answer:
                answer[name] = _resolve(send["url"], answer[name])
        uploads = answer.pop("uploads", {})
        answer["missing"] = list(uploads)
        for path, address in uploads.items():
            if path in sending.later and path in report.files:
                self._request("PUT", _resolve(send["url"], address), "application/octet-stream", report.files[path])
                answer["missing"].remove(path)
        return answer

    @staticmethod
    def _encode(report, accepts):
        if not report.files and MARKDOWN_TYPE in accepts:
            report.pack()  # Only to check it.
            return MARKDOWN_TYPE, report.dumps().encode()
        if ZIP_TYPE not in accepts:
            raise ValueError("this site doesn't accept this kind of report")
        return ZIP_TYPE, report.pack()

    def _request(self, method, url, kind=None, body=None):
        _address(url)
        headers = {"Content-Type": kind} if kind else {}
        response = self.http.request(method, url, content=body, headers=headers, follow_redirects=False)
        if response.is_success:
            return response
        detail = ""
        if response.headers.get("content-type", "").startswith("application/problem+json"):
            try:
                detail = str(response.json().get("detail", ""))
            except (ValueError, AttributeError):
                pass
        raise Refused(response.status_code, detail)

    def reports(self, address):
        """Yield the reporter's own reports, newest first, from a site's tracker.reports."""
        while address:
            page = self._request("GET", address).json()
            yield from page["reports"]
            address = page.get("next") and _resolve(address, page["next"])

    def read(self, address):
        """Return one tracked report, from the report address in an answer."""
        return self._request("GET", address).json()

    def reply(self, address, report):
        """Answer on a tracked report. The answer is a report too."""
        return self.send({"send": {"url": address, "later": True}}, report)

    def remove(self, address):
        """Remove a tracked report, after the reporter confirms."""
        self._request("DELETE", address)
