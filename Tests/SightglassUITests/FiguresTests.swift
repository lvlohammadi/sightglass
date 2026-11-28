import Testing
@testable import SightglassEngine
@testable import SightglassUI

@Suite struct CPUFiguresTests {
    @Test func oneCoreScaleMatchesActivityMonitor() {
        #expect(CPUFigures.owner(.measured(1.14), cores: 11, scale: .oneCore).inline == "114%")
        #expect(CPUFigures.owner(.measured(0.034), cores: 11, scale: .oneCore).inline == "3.4%")
        #expect(CPUFigures.owner(.measured(0), cores: 11, scale: .oneCore).inline == "0%")
    }

    @Test func wholeMachineScaleDividesByTheCores() {
        #expect(CPUFigures.owner(.measured(1.14), cores: 11, scale: .wholeMachine).inline == "10%")
        #expect(CPUFigures.owner(.measured(5.5), cores: 11, scale: .wholeMachine).inline == "50%")
    }

    @Test func unavailableStaysADash() {
        for scale in CPUScale.allCases {
            let shown = CPUFigures.owner(.unavailable("Waiting"), cores: 11, scale: scale)
            #expect(shown.inline == "—")
        }
        #expect(CPUFigures.busyCores(.unavailable("x"), cores: 11) == nil)
    }

    @Test func busyCoresSentence() {
        #expect(CPUFigures.busyCores(.measured(0.355), cores: 11) == "3.9 of 11 cores")
    }

    @Test func estimatesKeepTheirMark() {
        #expect(CPUFigures.owner(.estimated(0.5), cores: 11, scale: .oneCore).inline == "≈ 50%")
    }
}
