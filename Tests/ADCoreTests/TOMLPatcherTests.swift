import ADCore
import Testing

struct TOMLPatcherTests {
    @Test func updatesValuesWithoutReformattingTheFile() {
        let source = [
            "# My settings", "enabled  = true  # keep this", "unknown = { date = 1979-05-27 }",
            "", "[diff]   # Diff settings", "  context = 3 # context", "limit = 1.5e-3",
            "name = 'hash # in text'", "rules = [\"a, b\", 'c#d']   # keep too",
            "", "[shortcuts]", "\"nextHunk\" = [\"Cmd+Down\"]", "",
        ].joined(separator: "\r\n")
        let document = TOMLPatcher(source)
        #expect(document[.init("limit", section: "diff")] == .double(0.0015))
        #expect(document[.init("name", section: "diff")] == .string("hash # in text"))
        #expect(document[.init("rules", section: "diff")] == .strings(["a, b", "c#d"]))
        #expect(document[.init("nextHunk", section: "shortcuts")] == .strings(["Cmd+Down"]))
        let updated = document.patching([
            .init("enabled"): .bool(false),
            .init("context", section: "diff"): .integer(8),
            .init("rules", section: "diff"): .strings(["a#b", "x\ny"]),
            .init("algorithm", section: "diff"): .string("myers"),
            .init("font", section: "appearance"): .double(15),
        ])
        #expect(updated == [
            "# My settings", "enabled  = false  # keep this", "unknown = { date = 1979-05-27 }",
            "", "[diff]   # Diff settings", "  context = 8 # context", "limit = 1.5e-3",
            "name = 'hash # in text'", "rules = [\"a#b\", \"x\\ny\"]   # keep too",
            "algorithm = \"myers\"", "", "[shortcuts]", "\"nextHunk\" = [\"Cmd+Down\"]", "",
            "[appearance]", "font = 15.0", "",
        ].joined(separator: "\r\n"))
        #expect(TOMLPatcher(updated)[.init("rules", section: "diff")] == .strings(["a#b", "x\ny"]))
    }

    @Test func preservesCommentsInsideMultilineArraysAndUnknownValues() {
        let document = TOMLPatcher("""
        [diff]
        rules = [
          "old", # First rule

          'another', # Second rule
        ] # Rule list
        numbers = [
          21,
          42,
        ]
        description = '''
        [fake-section]
        context = 999
        '''
        context = 4
        """)
        let result = document.patching([.init("rules", section: "diff"): .strings(["regex:#foo", "lineComments"])])
        #expect(result.contains("  \"regex:#foo\", # First rule\n\n"))
        #expect(result.contains("  \"lineComments\", # Second rule\n] # Rule list"))
        #expect(result.contains("numbers = [\n  21,\n  42,\n]"))
        #expect(result.contains("description = '''\n[fake-section]\ncontext = 999\n'''"))
        let reread = TOMLPatcher(result)
        #expect(reread[.init("rules", section: "diff")] == .strings(["regex:#foo", "lineComments"]))
        #expect(reread[.init("context", section: "diff")] == .integer(4))
        #expect(reread[.init("context", section: "fake-section")] == nil)
    }

    @Test func addsToDottedTablesWithoutRedeclaringThem() {
        let original = "diff.algorithm = 'histogram' # fast\n\n[appearance]\npalette = 'git'\n"
        let result = TOMLPatcher(original).patching([.init("contextLines", section: "diff"): .integer(4)])
        #expect(result == "diff.algorithm = 'histogram' # fast\ndiff.contextLines = 4\n\n[appearance]\npalette = 'git'\n")
        #expect(TOMLPatcher(result)[.init("contextLines", section: "diff")] == .integer(4))
    }

}
