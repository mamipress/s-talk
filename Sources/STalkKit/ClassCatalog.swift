import Foundation

/// All runtime classes grouped by image, built off the main thread with message-free runtime calls.
final class ClassCatalog: @unchecked Sendable {
    struct Entry {
        let name: String
        let image: String
        let ref: Runtime.ClassRef
    }

    private(set) var entries: [Entry] = []          // sorted by name
    private(set) var images: [String] = []          // sorted display names
    private(set) var byImage: [String: [Entry]] = [:]
    private(set) var isLoaded = false

    /// Loads in the background and calls `done` on the main queue.
    func load(_ done: @escaping @Sendable () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var list: [Entry] = []
            var paths: [String: String] = [:]
            for c in Runtime.allClasses() {
                let image: String
                if let path = Runtime.image(c) {
                    if let d = paths[path] { image = d } else { image = Runtime.imageDisplayName(path); paths[path] = image }
                } else {
                    image = "Smalltalk (defined at run time)"
                }
                list.append(Entry(name: Runtime.name(c), image: image, ref: c))
            }
            list.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            var groups: [String: [Entry]] = [:]
            for e in list { groups[e.image, default: []].append(e) }
            let imgs = groups.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            DispatchQueue.main.async {
                self.entries = list
                self.byImage = groups
                self.images = imgs
                self.isLoaded = true
                done()
            }
        }
    }

    func entry(for ref: Runtime.ClassRef) -> Entry? { entries.first { $0.ref == ref } }
}
