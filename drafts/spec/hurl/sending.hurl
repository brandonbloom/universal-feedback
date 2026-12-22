# Rules from section 2 of sink.md. Run through ../conformance.py, which supplies
# the variables and the prepared bundles.

# A plain sentence is a report.
POST {{send}}
Content-Type: text/markdown
```
The captions freeze after I skip ahead.
```
HTTP *
[Asserts]
status >= 200
status < 300

# The character set may be spelled out.
POST {{send}}
Content-Type: text/markdown; charset=utf-8
```
Smaller, please.
```
HTTP *
[Asserts]
status >= 200
status < 300

# Every sink takes 64 KiB of text.
POST {{send}}
Content-Type: text/markdown
file,long.md;
HTTP *
[Asserts]
status >= 200
status < 300

# Other kinds of content are refused.
POST {{send}}
Content-Type: text/html
`<p>Hello</p>`
HTTP 415

# A report sent once...
POST {{send}}
Content-Type: application/zip
file,retry.ufb;
HTTP *
[Asserts]
status >= 200
status < 300

# ...can be sent again, even if the ZIP was packed differently.
POST {{send}}
Content-Type: application/zip
file,retry-repacked.ufb;
HTTP *
[Asserts]
status >= 200
status < 300

# The same ID with another message is refused.
POST {{send}}
Content-Type: application/zip
file,retry-new-message.ufb;
HTTP 409

# The same ID with another file is refused.
POST {{send}}
Content-Type: application/zip
file,retry-new-file.ufb;
HTTP 409

# The refusals changed nothing.
POST {{send}}
Content-Type: application/zip
file,retry.ufb;
HTTP *
[Asserts]
status >= 200
status < 300
