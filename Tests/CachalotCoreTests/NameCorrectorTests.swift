import Testing
@testable import CachalotCore

private func fx(_ key: String) -> String { EsFixture.string("name_corrector", key) }

struct NameCorrectorTests {
    @Test func fixesMisheardName() {
        #expect(NameCorrector.correct(fx("misheard_in"), names: ["Coordi"]) == fx("misheard_out"))
        #expect(NameCorrector.correct(fx("lower_in"), names: ["Coordi"]) == fx("lower_out"))
    }

    @Test func leavesOrdinaryWordsAlone() {
        let s = fx("ordinary")
        #expect(NameCorrector.correct(s, names: ["Coordi"]) == s)
    }

    @Test func shortNamesAreNotFuzzed() {
        #expect(NameCorrector.correct(fx("short_name"), names: ["Orca"]) == fx("short_name"))
    }
}
