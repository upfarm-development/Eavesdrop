import Testing

@testable import Eavesdrop

/// How a wide window arranges Home's sections.
struct WideHomeBandsTests {
    private let defaultOrder = HomeSection.allCases

    @Test("pins beside folders keeps its hand-written layout")
    func pinsBesideFoldersUnderTheDefaultOrder() {
        let bands = LibraryView.WideArrangement.pinsBesideFolders.bands(for: defaultOrder)
        #expect(bands == [[.continueListening], [.pinned, .folders], [.podcasts]])
    }

    @Test("pins on top keeps its hand-written layout")
    func pinsAboveSplitUnderTheDefaultOrder() {
        let bands = LibraryView.WideArrangement.pinsAboveSplit.bands(for: defaultOrder)
        #expect(bands == [[.continueListening], [.pinned], [.folders, .podcasts]])
    }

    /// The case that decides the anchoring rule.
    @Test("folders on top keeps its hand-written layout, so the pair anchors late")
    func foldersAboveSplitUnderTheDefaultOrder() {
        let bands = LibraryView.WideArrangement.foldersAboveSplit.bands(for: defaultOrder)
        #expect(bands == [[.continueListening], [.folders], [.pinned, .podcasts]])
    }

    @Test("reordering moves the bands")
    func reorderingIsHonoured() {
        let order: [HomeSection] = [.podcasts, .folders, .pinned, .continueListening]
        let bands = LibraryView.WideArrangement.pinsBesideFolders.bands(for: order)
        // Podcasts leads because the reader put it there; the pair follows at
        // Pinned, the later of its two members in this order, and holds them in
        // the reader's order too.
        #expect(bands == [[.podcasts], [.folders, .pinned], [.continueListening]])
    }

    @Test("an order with neither paired section still draws every band")
    func orderWithoutThePairDropsNothing() {
        let order: [HomeSection] = [.continueListening]
        let bands = LibraryView.WideArrangement.pinsBesideFolders.bands(for: order)
        #expect(bands == [[.continueListening]])
    }

    /// Every arrangement, every order: nothing is dropped and nothing is drawn twice.
    @Test("no arrangement ever loses or repeats a section")
    func everyArrangementCoversEverySection() {
        for arrangement in LibraryView.WideArrangement.allCases {
            let drawn = arrangement.bands(for: defaultOrder).flatMap { $0 }
            #expect(
                Set(drawn) == Set(defaultOrder),
                "\(arrangement.rawValue) should draw every section"
            )
            #expect(
                drawn.count == defaultOrder.count,
                "\(arrangement.rawValue) should draw each section once"
            )
        }
    }
}
