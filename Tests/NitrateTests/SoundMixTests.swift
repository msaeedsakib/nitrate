import Foundation
import Testing

@testable import Nitrate

/// One after the other, since each reader blocks a thread and with too many at once none goes on.
@Suite(.serialized)
struct SoundMixTests {
    private let video: TestVideo

    init() throws {
        video = try TestVideo()
    }

    /// The loudest sample of every tenth of a second, of a tone over a video of 2 seconds.
    private func loudness(volume: Double) async throws -> [Float] {
        let tone = (0..<48000 * 3).map { 0.4 * sin(2 * .pi * 440 * Float($0 % 4800) / 48000) }
        try video.makeSound("tone", tone)
        let contents = Contents(
            width: 1080, height: 1920, fps: 30, scenes: [SceneItem(name: "Scene", page: "strip.html", length: 2)],
            sounds: [Sound(name: "Tone", file: "/files/tone.wav", at: 0, volume: volume)])
        let sound = try await SoundMix.make(contents, folder: video.version)
        let samples = try await samples(of: sound.composition, sound.mix)
        return stride(from: 0, to: samples.count, by: 4800).map { samples[$0..<min($0 + 4800, samples.count)].map(abs).max()! }
    }

    private func isClose(_ found: some Sequence<Float>, to wanted: some Sequence<Float>) -> Bool {
        zip(found, wanted).allSatisfy { abs($0 - $1) < 0.005 }
    }

    @Test func aSoundThatWouldPlayOnFadesOut() async throws {
        let found = try await loudness(volume: 1)
        #expect(found.count == 20)
        #expect(isClose(found[..<15], to: Array(repeating: 0.4, count: 15)))
        #expect(isClose(found[15...], to: [0.4, 0.32, 0.24, 0.16, 0.08]))
    }

    @Test(arguments: [16000, 24000, 44100, 48000], [2.0, 100])
    func anAACSoundKeepsItsBeginning(rate: Int, at: Double) async throws {
        // A hit that is over after 6 milliseconds.
        try video.makeSound(
            "hit",
            (0..<rate / 2).map { index in
                let t = Float(index) / Float(rate)
                return t < 0.006 ? 0.8 * sin(2 * .pi * 1000 * t) : 0
            }, rate: rate, isAAC: true)
        func hit(at: Double) async throws -> [Float] {
            let contents = Contents(
                width: 1080, height: 1920, fps: 30, scenes: [SceneItem(name: "Scene", page: "strip.html", length: at + 1)],
                sounds: [Sound(name: "Hit", file: "/files/hit.m4a", at: at)])
            let sound = try await SoundMix.make(contents, folder: video.version)
            let start = Int(at * 48000)
            return Array(try await samples(of: sound.composition, sound.mix)[start..<start + 480])
        }
        let (found, wanted) = (try await hit(at: at), try await hit(at: 0))
        let loudest = { (samples: [Float]) in samples.indices.max { samples[$0] < samples[$1] }! }
        #expect(abs(found[loudest(found)] - wanted[loudest(wanted)]) < 0.05)
        #expect(abs(loudest(found) - loudest(wanted)) < 48)
    }

    @Test(arguments: [0, 0.5, 2])
    func theVolumeChangesTheLoudness(volume: Double) async throws {
        let found = try await loudness(volume: volume)
        #expect(isClose(found[..<15], to: Array(repeating: 0.4 * Float(volume), count: 15)))
    }
}
