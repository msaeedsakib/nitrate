/// Where a control belongs, and where its value is kept.
enum ControlPlace: Hashable, Sendable {
    case video, scene(String), captions
}

extension Contents {
    /// What a control stands at. A changed value that it does not take any more does not count.
    func value(of control: Control, in place: ControlPlace) -> ControlValue {
        let changed: [String: ControlValue] =
            switch place {
            case .video: [:]
            case .scene(let id): scenes.first { $0.id == id }?.values ?? [:]
            case .captions: captionsValues
            }
        guard let value = changed[control.name], control.takes(value) else { return control.value }
        return value
    }

    /// A number outside its ends goes to the nearer one. Anything else that the control does not take changes nothing. For
    /// the controls of a page only values that differ from the agent's are kept.
    mutating func set(_ control: Control, to value: ControlValue, in place: ControlPlace) {
        let value = control.nearest(to: value)
        guard control.takes(value) else { return }
        let changed = control.isAgents(value) ? nil : value
        switch place {
        case .video:
            guard let index = controls.firstIndex(where: { $0.name == control.name }) else { return }
            controls[index].value = value
        case .scene(let id):
            guard let index = scenes.firstIndex(where: { $0.id == id }) else { return }
            scenes[index].values[control.name] = changed
        case .captions:
            captionsValues[control.name] = changed
        }
    }
}

extension Control {
    fileprivate func nearest(to value: ControlValue) -> ControlValue {
        guard case .number(let number) = value, let min, let max else { return value }
        return .number(Swift.min(Swift.max(number, min), max))
    }

    /// The agent may have written a colour in capitals.
    fileprivate func isAgents(_ value: ControlValue) -> Bool {
        if type == .color, case .text(let new) = value, case .text(let own) = self.value {
            return new.lowercased() == own.lowercased()
        }
        return value == self.value
    }
}
