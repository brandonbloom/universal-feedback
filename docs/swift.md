# Swift SDK

[SDKs and tools](clients.html) · Alpha 0.1.0

Add the local swift directory as a Swift Package Manager dependency and link UFB. The package targets Swift 5.9+, iOS 15+ and macOS 12+. Its HTTP transport uses Foundation. Inject a Transport to customize networking or a Receiver for application tests.

```swift
import Foundation
import UFB

func report(to endpoint: URL) async throws -> Receipt {
    let client = Client(base: endpoint)
    let draft = try Manifest(message: "Playback paused", app: "Player")
    return try await client.submit(draft)
}
```

On Apple platforms use Artifact(name:mediaType:data:) to hash local evidence. Pass the artifact in the manifest and then call client.upload with the same bytes and receipt ID. Linux clients supply a digest. The Swift package implements HTTP submission, binary transfer, history and notes. Offline ZIP and native UI are future work.
