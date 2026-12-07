import Testing
@testable import BovedaCore

@Suite struct InputMaskTests {
    @Test func expiryGetsSlash() {
        #expect(InputMask.expiry("08") == "08")
        #expect(InputMask.expiry("083") == "08/3")
        #expect(InputMask.expiry("0830") == "08/30")
        #expect(InputMask.expiry("08/30") == "08/30")
        #expect(InputMask.expiry("083012") == "08/30")
        // Al borrar la última cifra no se queda una barra colgando.
        #expect(InputMask.expiry("08/") == "08")
    }

    @Test func birthDateGetsSlashes() {
        #expect(InputMask.birthDate("1504") == "15/04")
        #expect(InputMask.birthDate("15041990") == "15/04/1990")
    }

    @Test func cardNumberGroupsByFour() {
        #expect(InputMask.cardNumber("4111111111111111") == "4111 1111 1111 1111")
        #expect(InputMask.cardNumber("41111") == "4111 1")
    }
}
