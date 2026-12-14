// docs/ADOPTING.md's "Searching what is already in Spotlight" shows this file's
// code word for word, and scripts/check-readme-sample.py fails when its copy
// differs, so the two change together. AskReadmeApproachableTests builds it too,
// under the approachable posture, through a symlink to this path
// (Package.swift).
#if canImport(FoundationModels) && (os(iOS) || os(macOS) || os(visionOS))

import AskCore

/// Ask over the books this app files in Spotlight.
nonisolated struct SpotlightLibrary: AskSpotlightDomain {
    // What they are, and the `domainIdentifier` the app files them under.
    let spotlight = AskSpotlightItems("books the reader owns", kinds: ["book": "com.example.mylibrary.books"])

    let brand = AskBrand(
        title: "Ask My Library",
        appDirectory: "MyLibrary",
        logSubsystem: "com.example.mylibrary",
        help: "Gets answers about your books",
        firstScreenHeadline: "Ask about your books",
        firstScreenSentence: "Find, count and compare what is on your shelves.",
        nothingToAskCopy: "Add a book to start asking.",
        disclosureSentence: "Questions are answered on this device.",
        scopeCaveat: "Ask reads only your library. It can't search the web, and it can be wrong."
    )
}

#endif
