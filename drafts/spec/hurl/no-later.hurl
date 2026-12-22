# A sink that doesn't announce "later" refuses reports that need it.
POST {{send}}
Content-Type: application/zip
file,later.ufb;
HTTP 400
