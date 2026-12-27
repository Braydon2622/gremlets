import Testing
@testable import GremletsCore

@Suite struct DevRunTests {
    @Test func onlyABareBuildBesideTheRealAppIsRefused() {
        #expect(DevRun.refuses(bundleID: nil, ownHome: false, installedIsRunning: true))
        #expect(!DevRun.refuses(bundleID: "com.braydonhart.gremlets", ownHome: false, installedIsRunning: true), "the app itself")
        #expect(!DevRun.refuses(bundleID: nil, ownHome: true, installedIsRunning: true), "a test copy with its own home")
        #expect(!DevRun.refuses(bundleID: nil, ownHome: false, installedIsRunning: false), "nothing to get in the way of")
    }
}
