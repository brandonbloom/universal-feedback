# Rules from section 2.3 of sink.md, for sinks that announce "later".

# The sink stores the report and says where the missing files go.
POST {{send}}
Content-Type: application/zip
file,later.ufb;
HTTP *
[Captures]
first: jsonpath "$.uploads['attachments/first.log']"
second: jsonpath "$.uploads['attachments/second.log']"
[Asserts]
status >= 200
status < 300

# The wrong bytes are refused.
PUT {{first}}
Content-Type: application/octet-stream
file,wrong.log;
HTTP 400

# So are too few and too many.
PUT {{first}}
Content-Type: application/octet-stream
file,short.log;
HTTP 400

PUT {{first}}
Content-Type: application/octet-stream
file,extra.log;
HTTP 400

# The right bytes are stored.
PUT {{first}}
Content-Type: application/octet-stream
file,first.log;
HTTP *
[Asserts]
status >= 200
status < 300

# Sending the report again returns only what is still missing.
POST {{send}}
Content-Type: application/zip
file,later.ufb;
HTTP *
[Captures]
again: jsonpath "$.uploads['attachments/second.log']"
[Asserts]
status >= 200
status < 300
jsonpath "$.uploads['attachments/first.log']" not exists

# An upload address never shows the file.
GET {{again}}
HTTP *
[Asserts]
status >= 400
status < 500

PUT {{again}}
Content-Type: application/octet-stream
file,second.log;
HTTP *
[Asserts]
status >= 200
status < 300

# Nothing is missing any more.
POST {{send}}
Content-Type: application/zip
file,later.ufb;
HTTP *
[Asserts]
status >= 200
status < 300
body not contains "uploads"
