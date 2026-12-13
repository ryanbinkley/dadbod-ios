import AuthenticationServices
import DadBodCore
import SwiftUI

struct SignInView: View {
    @Environment(AppModel.self) private var model
    @State private var error: String?
    @State private var working = false

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Text("Write the workout in plain English.\nLog it in a few taps. Watch the numbers go up.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.85))
            if !model.hasServer {
                Text("DadBod's server isn't set up in this build yet (DADBOD_SERVER_HOST in Config/DadBod.xcconfig).")
                    .font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center)
            }
            if working {
                ProgressView().tint(Theme.gold).frame(height: 52)
            } else {
                SignInWithAppleButton(.signIn) { request in
                    request.requestedScopes = [.fullName]
                } onCompletion: { result in
                    handle(result)
                }
                .signInWithAppleButtonStyle(.white)
                .frame(height: 52)
                .disabled(!model.hasServer)
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
            }
        }
        .padding(28)
        .background(alignment: .top) {
            // The championship poster fills the top; the sign-in button sits on the black below.
            ZStack(alignment: .top) {
                Color.black
                Image("Poster")
                    .resizable()
                    .scaledToFit()
                    .overlay(alignment: .bottom) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 140)
                    }
            }
            .ignoresSafeArea()
        }
    }

    private func handle(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .failure(let err):
            if (err as? ASAuthorizationError)?.code == .canceled { return }
            error = err.localizedDescription
        case .success(let auth):
            guard let cred = auth.credential as? ASAuthorizationAppleIDCredential,
                  let data = cred.identityToken, let token = String(data: data, encoding: .utf8) else {
                error = "Apple didn't send a sign-in token. Try again."
                return
            }
            // Apple only sends the name the first time someone signs in.
            let name = cred.fullName.map { PersonNameComponentsFormatter.localizedString(from: $0, style: .default) }
            working = true
            Task {
                do { try await model.signIn(identityToken: token, name: name?.isEmpty == false ? name : nil) }
                catch { self.error = error.localizedDescription }
                working = false
            }
        }
    }
}
