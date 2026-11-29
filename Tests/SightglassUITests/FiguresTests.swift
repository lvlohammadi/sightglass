import Testing
@testable import SightglassEngine
@testable import SightglassUI

@Suite struct CPUFiguresTests {
    @Test func oneCoreScaleMatchesActivityMonitor() {
        #expect(CPUFigures.owner(.measured(1.14), cores: 11, scale: .oneCore).inline == "114%")
        #expect(CPUFigures.owner(.measured(0.034), cores: 11, scale: .oneCore).inline == "3.4%")
        #expect(CPUFigures.owner(.measured(0), cores: 11, scale: .oneCore).inline == "0.0%")
        #expect(CPUFigures.owner(.measured(0.0003), cores: 11, scale: .oneCore).inline == "<0.1%")
        #expect(CPUFigures.owner(.measured(0.234), cores: 11, scale: .oneCore).inline == "23.4%")
    }

    @Test func wholeMachineScaleDividesByTheCores() {
        #expect(CPUFigures.owner(.measured(1.14), cores: 11, scale: .wholeMachine).inline == "10.4%")
        #expect(CPUFigures.owner(.measured(5.5), cores: 11, scale: .wholeMachine).inline == "50.0%")
        #expect(CPUFigures.owner(.measured(11), cores: 11, scale: .wholeMachine).inline == "100%")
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
        #expect(CPUFigures.owner(.estimated(0.5), cores: 11, scale: .oneCore).inline == "≈ 50.0%")
    }
}
