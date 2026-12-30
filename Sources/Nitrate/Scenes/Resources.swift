import Foundation

/// What comes with the app for its pages and for the agent.
enum Resources {
    /// What the agent reads before it makes or changes a video.
    static let guidance = try! String(
        contentsOf: Bundle.module.url(forResource: "guidance", withExtension: "md")!, encoding: .utf8)
    /// The page for own clips, pictures and texts, and for captions without a page.
    static let own = Bundle.module.url(forResource: "own", withExtension: "html")!
    /// Where a `ScenePage` finds it. No file of a video can take this path.
    static let ownPage = "/.own/own.html"
    /// Put into every page before the page's own scripts.
    static let sceneScript = try! String(
        contentsOf: Bundle.module.url(forResource: "scene", withExtension: "js")!, encoding: .utf8)
}
