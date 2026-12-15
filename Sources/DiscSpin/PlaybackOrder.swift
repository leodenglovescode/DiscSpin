enum RepeatMode: String, CaseIterable {
    case off, disc, track

    var title: String {
        switch self {
        case .off: "Repeat Off"
        case .disc: "Repeat Disc"
        case .track: "Repeat Track"
        }
    }

    var next: Self {
        switch self {
        case .off: .disc
        case .disc: .track
        case .track: .off
        }
    }
}

struct PlaybackOrder {
    var repeatMode: RepeatMode
    let shuffled: Bool
    let indices: [Int]

    init(count: Int = 0, shuffled: Bool = false, repeatMode: RepeatMode = .off, startingAt start: Int? = nil) {
        self.repeatMode = repeatMode
        self.shuffled = shuffled
        let discOrder = Array(0..<count)
        if shuffled, let start, discOrder.contains(start) {
            indices = [start] + discOrder.filter { $0 != start }.shuffled()
        } else {
            indices = shuffled ? discOrder.shuffled() : discOrder
        }
    }

    func following(_ index: Int, automatic: Bool) -> Int? {
        guard let position = indices.firstIndex(of: index) else { return nil }
        if automatic, repeatMode == .track { return index }
        if position + 1 < indices.count { return indices[position + 1] }
        return repeatMode == .disc ? indices.first : nil
    }

    func preceding(_ index: Int) -> Int? {
        guard let position = indices.firstIndex(of: index) else { return nil }
        if position > 0 { return indices[position - 1] }
        return repeatMode == .disc ? indices.last : nil
    }
}
