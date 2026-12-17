import Foundation
import Testing
@testable import ObsidianCore

// ps right-aligns the pid column, so most lines start with spaces.
private let output = """
        1 /sbin/launchd
      412 /Bottle/wine/bin/wineserver
     5001 /usr/bin/arch -x86_64 /Bottle/wine/bin/wine obs_launcher.exe
     5002 /Bottle/wine-old/bin/wine
     5003 /Users/me/editor /Bottle/wine/notes.txt
    77777 /Bottle/wine/bin/wine
          not a process line
    """

private func matches(anywhere: Bool) -> [pid_t] {
    EngineWine.matches(in: output, under: ["/Bottle/wine", "/sbin"], anywhere: anywhere, excluding: 77777)
}

@Test func onlyExecutablesInsideARootCanBeSignalled() {
    #expect(matches(anywhere: false) == [412])
}

@Test func aRootAnywhereInTheCommandCountsAsRunning() {
    #expect(matches(anywhere: true) == [412, 5001, 5003])
}

@Test func aPhysicalPathMatchesLikeItsAlias() {
    let aliased = "  9 /private/tmp/Bottle/wine/bin/wineserver"
    #expect(EngineWine.matches(in: aliased, under: ["/tmp/Bottle/wine", "/private/tmp/Bottle/wine"], anywhere: false) == [9])
}
