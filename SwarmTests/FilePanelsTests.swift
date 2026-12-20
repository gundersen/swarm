import Foundation
import Testing
@testable import Swarm

@MainActor
struct FilePanelsTests {
    private let host = Host(name: "mini", address: "mini", user: "me")
    private let id = "mini:work"

    @Test func parentFolderNormalizesPaths() {
        #expect(FilePanels.parentFolder(of: "/Users/me/repo/docs/guide.md") == "/Users/me/repo/docs")
        #expect(FilePanels.parentFolder(of: "/README.md") == "/")
        #expect(FilePanels.parentFolder(of: "/a/b/../c/file.txt") == "/a/c")
    }

    @Test func openParentFolderFromDirectFileStartsBrowserAtParent() {
        let panels = FilePanels()
        panels.open(file: "/Users/me/Notes/Strategy/benchmarks.md", for: id, host: host)

        #expect(!panels.backLeadsToParent(of: "/Users/me/Notes/Strategy/benchmarks.md", for: id))

        panels.openParentFolder(of: "/Users/me/Notes/Strategy/benchmarks.md", for: id)

        #expect(panels.docStacks[id] == nil)
        #expect(panels.browserRoots[id] == "/Users/me/Notes/Strategy")
        #expect(panels.folderStacks[id] == nil)
        #expect(panels.isOpen(id))
    }

    @Test func openParentFolderPreservesBrowsingTrailWhenAlreadyInParent() {
        let panels = FilePanels()
        panels.browseFiles(for: id, from: "/repo")
        panels.folderStacks[id] = ["/repo/Swarm", "/repo/Swarm/Files"]
        panels.open(file: "/repo/Swarm/Files/PaneChrome.swift", for: id, host: host)

        #expect(panels.backLeadsToParent(of: "/repo/Swarm/Files/PaneChrome.swift", for: id))

        panels.openParentFolder(of: "/repo/Swarm/Files/PaneChrome.swift", for: id)

        #expect(panels.docStacks[id] == nil)
        #expect(panels.browserRoots[id] == "/repo")
        #expect(panels.folderStacks[id] == ["/repo/Swarm", "/repo/Swarm/Files"])
    }

    @Test func openParentFolderFromSearchOrLinkJumpsToFilesFolder() {
        let panels = FilePanels()
        panels.browseFiles(for: id, from: "/repo")
        panels.open(file: "/repo/Swarm/Files/PaneChrome.swift", for: id, host: host)

        #expect(!panels.backLeadsToParent(of: "/repo/Swarm/Files/PaneChrome.swift", for: id))

        panels.openParentFolder(of: "/repo/Swarm/Files/PaneChrome.swift", for: id)

        #expect(panels.docStacks[id] == nil)
        #expect(panels.browserRoots[id] == "/repo")
        #expect(panels.folderStacks[id] == ["/repo/Swarm/Files"])
    }

    @Test func openParentFolderFromStackedMarkdownLinkDoesNotTreatBackAsParent() {
        let panels = FilePanels()
        panels.browseFiles(for: id, from: "/repo")
        panels.open(file: "/repo/README.md", for: id, host: host)
        panels.open(file: "/repo/docs/guide.md", for: id, host: host)

        #expect(!panels.backLeadsToParent(of: "/repo/docs/guide.md", for: id))

        panels.openParentFolder(of: "/repo/docs/guide.md", for: id)

        #expect(panels.docStacks[id] == nil)
        #expect(panels.browserRoots[id] == "/repo")
        #expect(panels.folderStacks[id] == ["/repo/docs"])
    }

    @Test func goToFolderSetsBrowserRootWhenUnopened() {
        let panels = FilePanels()
        panels.open(file: "/repo/README.md", for: id, host: host)

        panels.go(to: "/other/dir", for: id)

        #expect(panels.docStacks[id] == nil)
        #expect(panels.browserRoots[id] == "/other/dir")
        #expect(panels.folderStacks[id] == nil)
        #expect(panels.isOpen(id))
    }
}
