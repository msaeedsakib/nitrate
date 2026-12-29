import SwiftUI

/// What `@State` does. `@State` itself is a macro since the SDK of macOS 27, and its plugin comes only with Xcode, while
/// the app is built with the command line tools alone.
typealias Local = SwiftUI.State
