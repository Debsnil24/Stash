import Foundation
import Testing
@testable import StashCore

@Test func sameStringHashesEqual() {
    #expect(ContentHasher.hash("hello") == ContentHasher.hash("hello"))
}

@Test func differentStringsHashDifferently() {
    #expect(ContentHasher.hash("hello") != ContentHasher.hash("hellp"))
}

@Test func hashIsSixtyFourHexCharacters() {
    let hash = ContentHasher.hash("hello")
    #expect(hash.count == 64)
    #expect(hash.allSatisfy { $0.isHexDigit && !$0.isUppercase })
}

@Test func dataAndItsUTF8StringHashIdentically() {
    #expect(ContentHasher.hash(Data("hello".utf8)) == ContentHasher.hash("hello"))
}
