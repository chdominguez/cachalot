import Testing
@testable import CachalotCore

struct NameCorrectorTests {
    @Test func fixesMisheardName() {
        #expect(NameCorrector.correct("Hola Gordi, qué tal?", names: ["Coordi"]) == "Hola Coordi, qué tal?")
        #expect(NameCorrector.correct("hola cordi", names: ["Coordi"]) == "hola Coordi")
    }

    @Test func leavesOrdinaryWordsAlone() {
        let s = "Coordina con el equipo, gordo, y abre la PR"
        #expect(NameCorrector.correct(s, names: ["Coordi"]) == "Coordina con el equipo, gordo, y abre la PR")
    }

    @Test func shortNamesAreNotFuzzed() {
        #expect(NameCorrector.correct("una orza", names: ["Orca"]) == "una orza")
    }
}
