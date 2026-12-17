import Testing
@testable import ObsidianCore

@Test func theAppDecidesWhatToDoAsItOpens() {
    let table: [(ready: Bool, needsSync: Bool, updated: Bool, AppOpening)] = [
        (true, false, false, .launch),
        (true, false, true, .launch),
        (false, true, true, .syncThenLaunch),
        (false, true, false, .showWindow),
        (false, false, true, .showWindow),
        (false, false, false, .showWindow),
    ]
    for (ready, needsSync, updated, expected) in table {
        #expect(AppOpening.decide(ready: ready, needsSync: needsSync, updated: updated) == expected)
    }
}
