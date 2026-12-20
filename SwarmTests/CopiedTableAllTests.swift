import Testing
@testable import Swarm

/// The Mac's selectable replies find the table under a right-click by its place among a reply's tables.
struct CopiedTableAllTests {
    @Test func findsEveryTableInOrder() {
        let reply = """
        Results:

        | Model | Median |
        | --- | ---: |
        | Fast | 12ms |

        Then the devices.

        | Device | Throughput |
        |:--|--:|
        | Phone | 140/s |
        | Mac | 900/s |
        """
        let tables = CopiedTable.all(in: reply)
        #expect(tables.count == 2)
        #expect(tables.first?.rows.first == ["Model", "Median"])
        #expect(tables.last?.rows.count == 3)
    }

    @Test func skipsTablesInsideFencedCode() {
        let reply = "```\n| a | b |\n| - | - |\n| 1 | 2 |\n```\n\n| x | y |\n| - | - |\n| 3 | 4 |"
        let tables = CopiedTable.all(in: reply)
        #expect(tables.map { $0.rows.first ?? [] } == [["x", "y"]])
    }

    @Test func plainPipesAreNotATable() {
        #expect(CopiedTable.all(in: "Run `a | b` then c | d.\n\nNo table here.").isEmpty)
    }
}
