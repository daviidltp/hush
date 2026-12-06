import AuthenticationServices
import BovedaCore
import SwiftUI

/// Autorrelleno de iOS: aparece al tocar la llave del teclado en un campo de contraseña o de código.
/// Pide Face ID nada más abrirse (o la contraseña maestra), sugiere las entradas de esa web y devuelve la elegida.
/// Desde iOS 26.2 también aparece al entrar o registrarte en una web o app, para guardar la contraseña nueva.
/// No se queda nada: cada vez abre la base, hace lo suyo y la olvida.
final class CredentialProviderViewController: ASCredentialProviderViewController {
    private let model = AutoFillModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        AppGroup.configure()
        model.finish = { [weak self] result in self?.finish(result) }
        let host = UIHostingController(rootView: AutoFillView().environment(model))
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        host.didMove(toParent: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Face ID solo funciona con el panel ya en pantalla.
        model.appeared = true
    }

    override func prepareCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier]) {
        model.start(mode: .password, services: serviceIdentifiers.map(\.identifier))
    }

    override func prepareOneTimeCodeCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier]) {
        model.start(mode: .oneTimeCode, services: serviceIdentifiers.map(\.identifier))
    }

    /// Sin desbloquear no hay nada que dar: siempre hace falta Face ID o la contraseña.
    override func provideCredentialWithoutUserInteraction(for credentialRequest: any ASCredentialRequest) {
        extensionContext.cancelRequest(withError: NSError(domain: ASExtensionErrorDomain, code: ASExtensionError.userInteractionRequired.rawValue))
    }

    // MARK: Guardar lo que escribes al entrar o registrarte (iOS 26.2)

    /// iOS pregunta primero sin enseñar nada. Sin abrir la base no se sabe si ya está, así que se pide el panel
    /// (Face ID y el aviso de guardar). Lo que rellena Hush no llega aquí: iOS ya no ofrece guardarlo.
    @available(iOS 26.2, *)
    override func performWithoutUserInteractionIfPossible(savePasswordRequest request: ASSavePasswordRequest) {
        // Contraseña generada en un formulario aún sin enviar: al enviarlo suele llegar otra petición con la misma cuenta.
        guard Preferences.offerSaveInAutoFill, request.event != .generatedPasswordFilled,
              !request.credential.password.isEmpty else { return cancel(.failed) }
        cancel(.userInteractionRequired)
    }

    @available(iOS 26.2, *)
    override func prepareInterface(for request: ASSavePasswordRequest) {
        let service = request.serviceIdentifier
        let isApp = service.type == .app
        model.start(save: .init(service: service.identifier, appName: isApp ? (service.displayName ?? request.title) : nil,
                                user: request.credential.user, password: request.credential.password))
    }

    private func cancel(_ code: ASExtensionError.Code) {
        extensionContext.cancelRequest(withError: NSError(domain: ASExtensionErrorDomain, code: code.rawValue))
    }

    private func finish(_ result: AutoFillModel.Result) {
        switch result {
        case let .password(user, password):
            extensionContext.completeRequest(withSelectedCredential: ASPasswordCredential(user: user, password: password))
        case let .code(code):
            extensionContext.completeOneTimeCodeRequest(using: ASOneTimeCodeCredential(code: code))
        case .saved:
            if #available(iOS 26.2, *) { extensionContext.completeSavePasswordRequest(completionHandler: nil) }
        case .cancel:
            cancel(.userCanceled)
        }
    }
}
