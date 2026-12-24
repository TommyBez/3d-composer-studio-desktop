extension Session {
    package var vocalRequests: [String: VocalRequest] {
        Dictionary(
            uniqueKeysWithValues: tracks.compactMap { track in
                track.take.map { (track.id, VocalRequest($0, in: self)) }
            })
    }
    package func prepareClips() throws -> [String: NativeClip] { try vocalRequests.mapValues(NativeClip.init) }
}

extension NativeClip {
    package convenience init(_ request: VocalRequest) throws {
        let pcm = try Vocals.prepare(request)
        try self.init(samples: pcm.left, right: pcm.right, start: pcm.start)
    }
}

package actor ClipLibrary {
    private var prepared: [VocalRequest: NativeClip] = [:]
    package init() {}
    package func clips(_ song: Session) throws -> [String: NativeClip] {
        let requests = song.vocalRequests
        var next = [VocalRequest: NativeClip]()
        var result = [String: NativeClip]()
        for t in song.tracks {
            guard let key = requests[t.id] else { continue }
            try Task.checkCancellation()
            if let clip = prepared[key] ?? next[key] {
                next[key] = clip
            } else {
                next[key] = try NativeClip(key)
            }
            result[t.id] = next[key]
        }
        try Task.checkCancellation()
        prepared = next
        return result
    }
}
