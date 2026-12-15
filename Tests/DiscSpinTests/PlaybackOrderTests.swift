import Testing
@testable import DiscSpin

@Test func shuffleKeepsTheSelectedTrackAndVisitsEveryTrackOnce() {
    let order = PlaybackOrder(count: 8, shuffled: true, startingAt: 4)
    var visited = [4]
    while visited.count <= 8, let next = visited.last.flatMap({ order.following($0, automatic: true) }) {
        #expect(order.preceding(next) == visited.last)
        visited.append(next)
    }
    #expect(visited.count == 8)
    #expect(visited.sorted() == Array(0..<8))
    #expect(order.indices.first == 4)
}

@Test func repeatDiscWrapsBothWaysAndRepeatTrackOnlyAffectsAutomaticAdvances() {
    var order = PlaybackOrder(count: 3, repeatMode: .disc)
    #expect(order.following(2, automatic: true) == 0)
    #expect(order.following(2, automatic: false) == 0)
    #expect(order.preceding(0) == 2)

    order.repeatMode = .track
    #expect(order.following(1, automatic: true) == 1)
    #expect(order.following(1, automatic: false) == 2)
    #expect(order.following(2, automatic: false) == nil)
    #expect(order.preceding(1) == 0)

    order.repeatMode = .off
    #expect(order.following(2, automatic: true) == nil)
    #expect(order.preceding(0) == nil)
}

@Test func repeatHandlesEmptyAndSingleTrackDiscs() {
    let empty = PlaybackOrder(repeatMode: .disc)
    #expect(empty.following(0, automatic: true) == nil)
    #expect(empty.preceding(0) == nil)

    let single = PlaybackOrder(count: 1, shuffled: true, repeatMode: .disc, startingAt: 0)
    #expect(single.indices == [0])
    #expect(single.following(0, automatic: true) == 0)
}
