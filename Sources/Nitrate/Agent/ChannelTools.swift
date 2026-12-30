import Foundation
import MCP

/// The tools for channels and their identities.
extension AgentTools {
    static func listChannels(_ model: AppModel) -> AgentTool {
        struct Listed: Encodable {
            let id: String
            let name: String
            let handle: String?
            let status: String
            let identity: IdentityAnswer?
            /// Said in place of an identity.
            let noIdentity: String?
        }
        return AgentTool(
            name: "list_channels",
            description: """
                Lists the user's YouTube channels: each one's ID, name, handle, status and identity, which says what the channel \
                is about and what its videos are like, with the paths of its pictures. A field that is not there is not set.
                """,
            input: input([:])
        ) { _, _ in
            .json(model.channels.present.map {
                Listed(
                    id: $0.id, name: $0.name, handle: $0.handle, status: $0.status.title,
                    identity: $0.identity.map { IdentityAnswer($0, model) },
                    noIdentity: $0.identity == nil ? "This channel has no identity." : nil)
            })
        }
    }

    static func updateIdentity(_ model: AppModel) -> AgentTool {
        AgentTool(
            name: "update_identity",
            description: """
                Changes the given fields of a channel's identity, leaves the others as they are, and gives the whole identity. \
                Only for when the user has asked for it. While a channel has no identity, `about` has to be given. Videos that \
                are made already stay as they are.
                """,
            input: input(
                [
                    "channel": channel,
                    "about": [
                        "type": "string", "description": "What the channel is about, in a sentence or two. It cannot be empty.",
                    ],
                    "styles": [
                        "type": "array", "items": ["type": "string"],
                        "description": """
                            Names of styles from list_styles, or texts of their own. They take the place of the ones before. An \
                            empty list clears them, and the agent then chooses.
                            """,
                    ],
                    "vibe": ["type": "string", "description": "How the videos should feel."],
                    "language": [
                        "type": "string",
                        "description": """
                            The language of captions, voice-overs, titles and descriptions: its English name or its code, such as \
                            en. It cannot be empty.
                            """,
                    ],
                    "voice": [
                        "type": "string",
                        "description": """
                            The voice of all voice-overs: a name or ID from list_voices, or "no voice". Empty for the agent to \
                            choose.
                            """,
                    ],
                    "usual_kind": [
                        "type": "string", "enum": ["short", "normal", ""],
                        "description": "The kind of a video when the user does not say. Empty for asking the user each time.",
                    ],
                    "anything_else": [
                        "type": "string", "description": "What every video should or should not do.",
                    ],
                    "pictures": [
                        "type": "array", "items": ["type": "string"],
                        "description": """
                            Absolute paths of pictures on this Mac, which are copied into the app's data. They take the place of \
                            the ones before.
                            """,
                    ],
                ], required: ["channel"])
        ) { arguments, _ in
            let id = try arguments.channel(model.channels).id
            let about: String? = try arguments.optional("about")
            let styles: [String]? = try arguments.optional("styles")
            let vibe: String? = try arguments.optional("vibe")
            let language = try arguments.optional("language").map(language)
            let usualKind: String? = try arguments.optional("usual_kind")
            let anythingElse: String? = try arguments.optional("anything_else")
            let pictures: [String]? = try arguments.optional("pictures")
            if let usualKind, !usualKind.isBlank, Kind(rawValue: usualKind) == nil {
                throw refusal("There is no kind \"\(usualKind)\". It is short or normal.")
            }
            for picture in pictures ?? [] where !picture.hasPrefix("/") || SmallPicture.read(URL(filePath: picture)) == nil {
                throw refusal("\"\(picture)\" is not the absolute path of a picture that can be read.")
            }
            let voice: VoiceChoice?? =
                if let name: String = try arguments.optional("voice") { try await self.voice(name, model) } else { nil }

            // The user can have changed or removed it while the voices were read.
            var identity = try arguments.channel(model.channels).identity ?? Identity()
            if let about { identity.about = about }
            if let styles { identity.styles = styles.reduce([]) { model.styles.adding($1, to: $0) } }
            if let vibe { identity.vibe = vibe }
            if let language { identity.language = language.id }
            if let voice { identity.voice = voice }
            if let usualKind { identity.usualKind = Kind(rawValue: usualKind) }
            if let anythingElse { identity.anythingElse = anythingElse }
            if let pictures { identity.pictures = pictures }
            do {
                try model.channels.setIdentity(identity, for: id)
            } catch IdentityProblem.noAbout {
                throw refusal(
                    about == nil
                        ? "The channel has no identity yet, so `about` has to be given." : "`about` cannot be empty.")
            }
            return .json(IdentityAnswer(try arguments.channel(model.channels).identity ?? identity, model))
        }
    }

    private static let channel: Value = ["type": "string", "description": "The channel's ID, handle or name."]

    private static func refusal(_ why: String) -> ToolProblem {
        ToolProblem(message: "\(why) Nothing was changed.")
    }

    private static func language(_ text: String) throws -> Language {
        guard let language = Language.named(text) else {
            throw refusal(
                text.isBlank
                    ? "`language` cannot be empty."
                    : "There is no language \"\(text)\" in the Mac's list. Give its English name or its code, such as en.")
        }
        return language
    }

    /// Nothing for an empty text, with which the agent chooses.
    private static func voice(_ text: String, _ model: AppModel) async throws -> VoiceChoice? {
        if text.isBlank { return nil }
        if text.caseInsensitiveCompare("no voice") == .orderedSame { return .noVoice }
        guard model.models.hasKey else {
            throw refusal(
                "Picking a voice needs a Google AI Studio key, which the user can add in Settings. \"no voice\" and an empty text "
                    + "work without one.")
        }
        let voices = try await model.models.google.voices()
        guard
            let voice = voices.first(where: { $0.id == text })
                ?? voices.first(where: { $0.name.caseInsensitiveCompare(text) == .orderedSame })
        else { throw refusal("There is no voice \"\(text)\". list_voices gives the ones there are.") }
        return .voice(id: voice.id, name: voice.name)
    }
}

/// A channel's identity as the agent sees it.
struct IdentityAnswer: Encodable {
    struct NamedVoice: Encodable {
        let id: String
        let name: String
    }

    let about: String
    let styles: [StyleAnswer]
    /// Said in place of styles.
    let noStyle: String?
    let vibe: String?
    let language: String
    let languageCode: String
    let voice: NamedVoice?
    /// Said in place of a voice.
    let noVoice: String?
    let usualKind: Kind?
    let anythingElse: String?
    let pictures: [String]

    @MainActor
    init(_ identity: Identity, _ model: AppModel) {
        about = identity.about
        styles = identity.styles.map { StyleAnswer(model.styles.resolve($0), model.styles) }
        noStyle = styles.isEmpty ? "No style is set. The choice is yours." : nil
        vibe = identity.vibe.isBlank ? nil : identity.vibe
        language = Language.named(identity.language)?.name ?? identity.language
        languageCode = identity.language
        (voice, noVoice) =
            switch identity.voice {
            case .voice(let id, let name): (NamedVoice(id: id, name: name), nil)
            case .noVoice: (nil, "The videos of this channel have no voice-over.")
            case nil: (nil, "No voice is set. The choice is yours.")
            }
        usualKind = identity.usualKind
        anythingElse = identity.anythingElse.isBlank ? nil : identity.anythingElse
        pictures = identity.pictures.map { model.channels.identityPicture($0).path }
    }
}

extension Arguments {
    /// The channel that the argument `channel` names with its ID, handle or name. Only a tool that just reads takes a removed
    /// one too.
    @MainActor
    func channel(_ channels: Channels, removedToo: Bool = false) throws -> Channel {
        try channels.existing(required("channel"), removedToo: removedToo)
    }
}

extension Channels {
    /// The channel with this ID, handle or name, or an error in words for the agent.
    func existing(_ text: String, removedToo: Bool = false) throws -> Channel {
        func isSame(_ other: String?) -> Bool { other?.caseInsensitiveCompare(text) == .orderedSame }
        if let channel = channel(text) { return try checked(channel, removedToo) }
        let found = list.filter { isSame($0.handle) || isSame($0.name) || isSame($0.handle?.replacing("@", with: "")) }
        // One that is there comes before a removed one of the same name.
        let present = found.filter { $0.status != .removed }
        let fitting = present.isEmpty ? found : present
        guard let channel = fitting.first else {
            throw ToolProblem(message: "There is no channel \"\(text)\" in Nitrate. list_channels gives the ones there are.")
        }
        if fitting.count > 1 {
            throw ToolProblem(message: "Several channels are called \"\(text)\". Give the ID of one from list_channels.")
        }
        return try checked(channel, removedToo)
    }

    private func checked(_ channel: Channel, _ removedToo: Bool) throws -> Channel {
        if channel.status == .removed, !removedToo {
            throw ToolProblem(
                message: "The channel \"\(channel.name)\" was removed from Nitrate. It can be used again once the user has "
                    + "connected it again.")
        }
        return channel
    }
}
