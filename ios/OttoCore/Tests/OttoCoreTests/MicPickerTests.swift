import Testing
@testable import OttoCore

@Suite struct MicPickerTests {
  @Test func prefersTheGlassesNameOverAirPods() {
    #expect(MicPicker.pick(["AirPods Pro", "Sam's Ray-Ban Meta"], glassesName: "Sam's Ray-Ban Meta") == 1)
  }

  @Test func fallsBackToGlassesWords() {
    #expect(MicPicker.pick(["AirPods Pro", "Ray-Ban Meta 0A1B"], glassesName: nil) == 1)
    #expect(MicPicker.pick(["AirPods Pro", "Meta glasses"], glassesName: "Something else") == 1)
  }

  @Test func singleMicIsUsed() {
    #expect(MicPicker.pick(["My Specs"], glassesName: nil) == 0)
  }

  @Test func ambiguousGivesNil() {
    #expect(MicPicker.pick(["AirPods Pro", "Beats"], glassesName: nil) == nil)
    #expect(MicPicker.pick([], glassesName: "Ray-Ban") == nil)
  }
}
