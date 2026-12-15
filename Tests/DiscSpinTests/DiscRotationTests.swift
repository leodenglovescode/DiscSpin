import Foundation
import Testing
@testable import DiscSpin

@Test func discArtworkStaysSharpAtLowSpeedThenBlendsContinuously() {
    #expect(DiscArtworkExposures.blendPosition(rpm: 0) == 0)
    #expect(DiscArtworkExposures.blendPosition(rpm: 60) == 0)
    #expect(DiscArtworkExposures.blendPosition(rpm: 120) == 0)
    #expect(DiscArtworkExposures.blendPosition(rpm: 121) > 0)
    #expect(DiscArtworkExposures.blendPosition(rpm: 220) < DiscArtworkExposures.blendPosition(rpm: 221))
    #expect(DiscArtworkExposures.blendPosition(rpm: 500) == 3)
}

@Test func simulatedDiscSlowsTowardTheOuterTracks() {
    let inner = DiscRotation.simulatedRPM(progress: 0)
    let middle = DiscRotation.simulatedRPM(progress: 0.5)
    let outer = DiscRotation.simulatedRPM(progress: 1)
    #expect((495...498).contains(inner))
    #expect((213...215).contains(outer))
    #expect(outer < middle && middle < inner)
}

@Test func simulatedDiscChangesSpeedWithoutJumpingAndCoastsToAStop() {
    let start = Date(timeIntervalSinceReferenceDate: 0)
    var rotation = DiscRotation()
    rotation.retarget(480, over: 1, at: start)
    #expect(rotation.angle(at: start.advanced(by: 0.5)) < 480 * 6 * 0.5)

    let seek = start.advanced(by: 2)
    let beforeSeek = rotation.angle(at: seek)
    rotation.retarget(250, over: 1, at: seek)
    #expect(rotation.angle(at: seek) == beforeSeek.truncatingRemainder(dividingBy: 360))

    let pause = start.advanced(by: 4)
    rotation.retarget(0, over: 1, at: pause)
    let stopped = pause.advanced(by: 1)
    #expect(rotation.angle(at: stopped) > rotation.angle(at: pause))
    #expect(rotation.angle(at: stopped) == rotation.angle(at: stopped.advanced(by: 2)))
    #expect(rotation.hasFinishedCoasting(at: stopped))
}
