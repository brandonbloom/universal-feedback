# Python SDK

Run this example from the [source checkout](start.html) in the activated Python environment. It creates a local file without contacting a receiver.

```python
from ufb.archive import compose, pack, unpack

manifest, parts = compose("Playback paused", app="Player")
pack("playback.ufb", manifest, parts)
saved, evidence = unpack("playback.ufb")
print(saved.message)
```

After review, send the saved report to the local receiver. Retry with the same manifest and evidence to resume.

```python
from ufb.client import Client

client = Client("http://127.0.0.1:8787")
receipt = client.send(saved, evidence)
print(client.read(receipt.id).received)
```
