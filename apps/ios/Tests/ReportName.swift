@testable import Foundation
@testable import UFBApp

// The Swift SDK has a Report too. The tests mean the app's own draft.
typealias Report = UFBApp.Report

/// A made-up tracker. Tests that need the app to know it call `useSampleTracker()` first.
let sampleTracker = Tracker(origin: URL(string: "https://tracker.example.net")!, visibility: .private)

func useSampleTracker(usual: Bool = false) {
    Trackers.use([sampleTracker])
    Trackers.usual = usual ? sampleTracker : nil
}

func forgetTrackers() {
    Trackers.use([])
    Trackers.usual = nil
}
