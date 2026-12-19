import Foundation
import Testing

@testable import MiriCore

struct TOMLParsingTests {
    @Test func readsScalarsTablesAndArrays() throws {
        let document = try TOMLDocument(
            """
            # Comment
            title = "Miri" # trailing
            literal = 'C:\\path'
            count = 1_000
            hex = 0xff
            ratio = 0.66
            exponent = 5e-1
            enabled = true
            day = 1979-05-27
            moment = 1979-05-27 07:32:00Z
            [options]
            preset_column_widths = [
              0.25, # first
              0.5,
            ]
            [windows.all]
            title = ".*"
            inline = { a = 1, b.c = "x" }
            [[rules]]
            name = "one"
            [[rules]]
            name = "two"
            """)
        #expect(document.value(at: ["title"]) == .string("Miri"))
        #expect(document.value(at: ["literal"]) == .string("C:\\path"))
        #expect(document.value(at: ["count"]) == .integer(1000))
        #expect(document.value(at: ["hex"]) == .integer(255))
        #expect(document.value(at: ["ratio"]) == .float(0.66))
        #expect(document.value(at: ["exponent"]) == .float(0.5))
        #expect(document.value(at: ["enabled"]) == .boolean(true))
        #expect(document.value(at: ["day"]) == .dateTime("1979-05-27"))
        #expect(document.value(at: ["moment"]) == .dateTime("1979-05-27 07:32:00Z"))
        #expect(document.value(at: ["options", "preset_column_widths"]) == .array([.float(0.25), .float(0.5)]))
        #expect(document.value(at: ["windows", "all", "inline", "b", "c"]) == .string("x"))
        #expect(
            document.value(at: ["rules"])
                == .array([.table(["name": .string("one")]), .table(["name": .string("two")])]))
    }

    @Test func readsStringEscapesAndMultilineStrings() throws {
        let document = try TOMLDocument(
            #"""
            escaped = "tab\tquote\"unicode\u00E9"
            multi = """
            first \
              second"""
            raw = '''
            keep \n this'''
            quotes = """a""\""""
            "quoted key" = 1
            """#)
        #expect(document.value(at: ["escaped"]) == .string("tab\tquote\"unicode\u{E9}"))
        #expect(document.value(at: ["multi"]) == .string("first second"))
        #expect(document.value(at: ["raw"]) == .string("keep \\n this"))
        #expect(document.value(at: ["quotes"]) == .string("a\"\"\""))
        #expect(document.value(at: ["quoted key"]) == .integer(1))
    }

    @Test(arguments: [
        ("a = 1\na = 2", 2),
        ("[a]\n[a]", 2),
        ("a = ", 1),
        ("a = \"open", 1),
        ("a = [1, 2", 1),
        ("a = 1 b = 2", 1),
        ("a = { b = 1 }\n[a]", 2),
        ("a = 01", 1),
        ("a = 0_1", 1),
        ("a = 1__0", 1),
        ("a = 1_", 1),
        ("a = 1._0", 1),
        ("a = 1e_1", 1),
        ("ok = 1\n\nbad = nope", 3),
        ("a.b = 1\n[a]", 2),
        ("[a.b]\n[a]\nb.c = 1", 3),
        ("s = \"\"\"\na \\\n\rb\"\"\"", 3),
        ("s = \"\\x4\"", 1),
        ("s = \"\\x+1\"", 1),
        ("s = \"\\u+041\"", 1),
        ("a = { , }", 1),
        ("a = { x = 1, , }", 1),
        ("a = {\n x = 1\n y = 2\n}", 3),
        ("t = 12:34.5", 1),
        ("t = 1979-05-27T07:32.5Z", 1),
        ("t = 1979-05-27T24:00Z", 1),
        ("t = 1979-05-27T07:32+24:00", 1),
        ("a = 1\n\u{FEFF}b = 2", 2),
        ("\u{FEFF}\u{FEFF}a = 1", 1),
    ])
    func reportsErrorsWithLines(source: String, line: Int) {
        #expect {
            try TOMLDocument(source)
        } throws: { error in
            guard let error = error as? TOMLError else { return false }
            return error.line == line && !error.message.isEmpty
        }
    }

    @Test func parsesUnderscoreSeparatedNumbers() throws {
        let document = try TOMLDocument(
            """
            int = 1_000_000
            float = 1_234.5_6e+1_0
            hex = 0xde_ad
            oct = 0o7_5_5
            bin = 0b1010_0101
            """)
        #expect(document.value(at: ["int"]) == .integer(1_000_000))
        #expect(document.value(at: ["float"]) == .float(1234.56e10))
        #expect(document.value(at: ["hex"]) == .integer(0xDEAD))
        #expect(document.value(at: ["oct"]) == .integer(0o755))
        #expect(document.value(at: ["bin"]) == .integer(0b1010_0101))
    }

    @Test func parsesTOML11EscapesMultilineInlineTablesTimesAndBOM() throws {
        let document = try TOMLDocument(
            "\u{FEFF}"
                + #"""
                hex = "\x41\x00\xff"
                multi_hex = """\x41\e"""
                "\x42" = 2
                short_time = 12:34
                local_dt = 1979-05-27 07:32
                offset_dt = 1979-05-27T07:32+05:30
                utc_dt = 1979-05-27t07:32z
                empty_inline = {
                  # comment inside empty inline table
                }
                inline = {
                  first = 1, # comment
                  nested = {
                    a = "ok",
                  },
                  second = 2,
                }
                """#)
        #expect(document.value(at: ["hex"]) == .string("A\u{00}\u{FF}"))
        #expect(document.value(at: ["multi_hex"]) == .string("A\u{1B}"))
        #expect(document.value(at: ["B"]) == .integer(2))
        #expect(document.value(at: ["short_time"]) == .dateTime("12:34"))
        #expect(document.value(at: ["local_dt"]) == .dateTime("1979-05-27 07:32"))
        #expect(document.value(at: ["offset_dt"]) == .dateTime("1979-05-27T07:32+05:30"))
        #expect(document.value(at: ["utc_dt"]) == .dateTime("1979-05-27t07:32z"))
        #expect(document.value(at: ["empty_inline"]) == .table([:]))
        #expect(document.value(at: ["inline", "first"]) == .integer(1))
        #expect(document.value(at: ["inline", "nested", "a"]) == .string("ok"))
        #expect(document.value(at: ["inline", "second"]) == .integer(2))

        let bomOnly = try TOMLDocument("\u{FEFF}")
        #expect(bomOnly.root == .table([:]))
    }

    @Test func readsEveryTOMLExampleInTheEngineDocumentation() throws {
        let markdown = try String(contentsOf: engineDirectory.appending(path: "CONFIGURATION.md"), encoding: .utf8)
        let blocks = markdown.matches(of: /```toml\n([\s\S]*?)```/).map { String($0.1) }
        #expect(blocks.count > 5)
        for block in blocks {
            #expect(throws: Never.self, "\(block)") { try TOMLDocument(block) }
        }
    }

    private var engineDirectory: URL {
        URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../vendor/paneru").standardized
    }
}

struct TOMLEditingTests {
    private let source = """
        # Miri configuration
        [options]
        preset_column_widths = [0.25, 0.5] # keep this comment
        focus_follows_mouse = false

        # Padding section
        [padding]
        top = 4

        [windows.firefox]
        bundle_id = "org.mozilla.firefox"
        """

    @Test func replacesAValueInPlaceAndKeepsComments() throws {
        let document = try TOMLDocument(source).setting(
            .array([.float(0.33), .float(0.66)]), table: ["options"], key: "preset_column_widths")
        #expect(
            document.text
                == source.replacing(
                    "[0.25, 0.5] # keep this comment", with: "[0.33, 0.66] # keep this comment"))
    }

    @Test func insertsAMissingKeyAtTheEndOfItsTable() throws {
        let document = try TOMLDocument(source).setting(.integer(4), table: ["padding"], key: "left")
        #expect(document.text == source.replacing("top = 4\n", with: "top = 4\nleft = 4\n"))
    }

    @Test func appendsAMissingTable() throws {
        let document = try TOMLDocument(source).setting(.boolean(true), table: ["miri"], key: "launch_at_login")
        #expect(document.text == source + "\n\n[miri]\nlaunch_at_login = true\n")
        let empty = try TOMLDocument("").setting(.integer(8), table: ["miri"], key: "inner_gap")
        #expect(empty.text == "[miri]\ninner_gap = 8\n")
    }

    @Test func insertsAfterAHeaderWithoutStatements() throws {
        let document = try TOMLDocument("[miri]\n[options]\n").setting(.integer(1), table: ["miri"], key: "a")
        #expect(document.text == "[miri]\na = 1\n[options]\n")
    }

    @Test func removesOnlyTheStatementLine() throws {
        let document = try TOMLDocument(source).removing(table: ["options"], key: "focus_follows_mouse")
        #expect(document.text == source.replacing("focus_follows_mouse = false\n", with: ""))
        let unchanged = try document.removing(table: ["options"], key: "missing")
        #expect(unchanged.text == document.text)
    }

    @Test func refusesKeysDefinedInFormsItDoesNotRewrite() throws {
        let inline = try TOMLDocument("padding = { top = 1 }\n")
        #expect(throws: TOMLEditError.notEditable(path: "padding.top")) {
            try inline.setting(.integer(2), table: ["padding"], key: "top")
        }
        #expect(throws: TOMLEditError.notEditable(path: "padding.top")) {
            try inline.removing(table: ["padding"], key: "top")
        }
        #expect(throws: TOMLEditError.notEditable(path: "padding.left")) {
            try inline.setting(.integer(2), table: ["padding"], key: "left")
        }
        let dotted = try TOMLDocument("padding.top = 1\n")
        #expect(throws: TOMLEditError.notEditable(path: "padding.top")) {
            try dotted.setting(.integer(2), table: ["padding"], key: "top")
        }
        #expect(throws: TOMLEditError.notEditable(path: "padding.top")) {
            try dotted.removing(table: ["padding"], key: "top")
        }
    }

    @Test func encodesValuesThatReadBackUnchanged() throws {
        let values: [TOMLValue] = [
            .string("quote \" backslash \\ newline \n"), .float(1), .float(0.33), .float(-2.5e-7),
            .integer(-3), .boolean(false), .array([]), .array([.string("a"), .integer(1)]),
        ]
        for value in values {
            let document = try TOMLDocument("").setting(value, table: ["t"], key: "key with space")
            #expect(document.value(at: ["t", "key with space"]) == value)
        }
    }

    @Test func listsSubtableNamesInHeaderOrderThenSortedInlineOrDotted() throws {
        let document = try TOMLDocument(
            """
            [windows]
            scalar = 1
            zeta = { title = ".*" }
            alpha.title = ".*"

            [windows.second]
            title = ".*"

            [windows.first]
            title = ".*"
            """)
        #expect(document.subtableNames(in: ["windows"]) == ["second", "first", "alpha", "zeta"])
        #expect(document.subtableNames(in: ["missing"]).isEmpty)
    }

    @Test func swapsTwoTableSectionsPreservingExtraKeysAndEOFNewlines() throws {
        let document = try TOMLDocument(
            "[windows.first]\n# keep\ntitle = \"a\"\n\n[windows.middle]\ntitle = \"m\"\n\n[windows.last]\ntitle = \"b\""
        )
        let swapped = try document.swappingTables(["windows", "last"], ["windows", "first"])
        #expect(swapped.subtableNames(in: ["windows"]) == ["last", "middle", "first"])
        #expect(swapped.text.contains("# keep\n"))
        #expect(swapped.value(at: ["windows", "first", "title"]) == .string("a"))
        #expect(swapped.value(at: ["windows", "last", "title"]) == .string("b"))
        let restored = try swapped.swappingTables(["windows", "first"], ["windows", "last"])
        #expect(restored.text == document.text)
    }

    @Test func removesATableSectionAndRefusesInlineTable() throws {
        let document = try TOMLDocument(source)
        let removed = try document.removingTable(["padding"])
        #expect(removed.value(at: ["padding"]) == nil)
        #expect(removed.value(at: ["options", "focus_follows_mouse"]) == .boolean(false))
        #expect(removed.value(at: ["windows", "firefox", "bundle_id"]) == .string("org.mozilla.firefox"))
        let inline = try TOMLDocument("padding = { top = 1 }\n")
        #expect(throws: TOMLEditError.notEditable(path: "padding")) {
            try inline.removingTable(["padding"])
        }
    }

    @Test func swapsAndRemovesCRLFTableSectionsWithoutLeavingBareCarriageReturn() throws {
        let crlf = "[windows.first]\r\ntitle = \"a\"\r\n\r\n[windows.last]\r\ntitle = \"b\""
        let document = try TOMLDocument(crlf)
        let swapped = try document.swappingTables(["windows", "first"], ["windows", "last"])
        #expect(swapped.subtableNames(in: ["windows"]) == ["last", "first"])
        #expect(swapped.value(at: ["windows", "first", "title"]) == .string("a"))
        #expect(swapped.value(at: ["windows", "last", "title"]) == .string("b"))
        let restored = try swapped.swappingTables(["windows", "last"], ["windows", "first"])
        #expect(restored.text == crlf)

        let withTrailingCRLF = "[a]\r\nx = 1\r\n\r\n[b]\r\ny = 2\r\n"
        let removedFirst = try TOMLDocument(withTrailingCRLF).removingTable(["a"])
        #expect(removedFirst.text == "[b]\r\ny = 2\r\n")
        let removedSecond = try TOMLDocument(withTrailingCRLF).removingTable(["b"])
        #expect(removedSecond.text == "[a]\r\nx = 1\r\n")
    }

    @Test func appendsSuperTableHeaderWhenParentExistsImplicitlyAndHandlesNaN() throws {
        let implicitParent = try TOMLDocument("[swipe.gesture]\nfingers_count = 4\n")
        let updated = try implicitParent.setting(.float(0.5), table: ["swipe"], key: "sensitivity")
        #expect(updated.value(at: ["swipe", "sensitivity"]) == .float(0.5))
        #expect(updated.value(at: ["swipe", "gesture", "fingers_count"]) == .integer(4))

        let nanDoc = try TOMLDocument("").setting(.float(.nan), table: ["t"], key: "x")
        guard case .float(let parsed) = nanDoc.value(at: ["t", "x"]) else {
            Issue.record("Expected float NaN, got \(String(describing: nanDoc.value(at: ["t", "x"])))")
            return
        }
        #expect(parsed.isNaN)
    }

    @Test func preservesLeadingUTF8BOMAcrossEditsAndSwaps() throws {
        let bomDoc = try TOMLDocument("\u{FEFF}[windows.first]\ntitle = \"a\"\n\n[windows.second]\ntitle = \"b\"\n")
        let withRoot = try bomDoc.setting(.integer(1), table: [], key: "version")
        #expect(withRoot.text.unicodeScalars.first == "\u{FEFF}")
        #expect(withRoot.value(at: ["version"]) == .integer(1))
        #expect(withRoot.value(at: ["windows", "first", "title"]) == .string("a"))

        let removedRoot = try withRoot.removing(table: [], key: "version")
        #expect(removedRoot.text == bomDoc.text)

        let swapped = try bomDoc.swappingTables(["windows", "first"], ["windows", "second"])
        #expect(swapped.text.unicodeScalars.first == "\u{FEFF}")
        #expect(swapped.subtableNames(in: ["windows"]) == ["second", "first"])

        let removedFirst = try bomDoc.removingTable(["windows", "first"])
        #expect(removedFirst.text.unicodeScalars.first == "\u{FEFF}")
        #expect(removedFirst.subtableNames(in: ["windows"]) == ["second"])

        let bomEmpty = try TOMLDocument("\u{FEFF}")
        let addedSection = try bomEmpty.setting(.integer(8), table: ["miri"], key: "inner_gap")
        #expect(addedSection.text == "\u{FEFF}[miri]\ninner_gap = 8\n")
        let addedRoot = try bomEmpty.setting(.boolean(true), table: [], key: "enabled")
        #expect(addedRoot.text == "\u{FEFF}enabled = true\n")
    }
}
