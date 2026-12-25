import Foundation
import FyreCraneMock
import Synchronization

extension ShowcaseFixtures {
    // MARK: - Screen 4: The form with a server (/forms)

    /// What the `<WebForm>` of the page has, and what its server has said about the last one.
    struct SignUp {
        var name = ""
        var answer: String?
        var isWrong = false

        /// A page starts at its top. So the answer of the server has the form there, where the user sees it at once.
        var isAtTop: Bool { answer != nil }
    }

    /// The server of the page. As on the web, it answers a wrong value with `422` and the same page.
    static func formsServer() -> @Sendable (FyreRouteRequest) -> FyreRouteResponse {
        let members = SignUpCounter()
        return { request in
            guard request.method == "POST" else { return .vml(activeFormsVML) }
            let data = Dictionary(request.formData.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
            let name = data["name", default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty || name.lowercased() == "fyre" {
                let problem = name.isEmpty ? "Please enter a name." : "\u{201C}\(name)\u{201D} is taken. Please choose another name."
                return .vml(activeFormsVML(SignUp(name: name, answer: problem, isWrong: true)), status: 422)
            }
            let news = data["news"].map { "The newsletter comes \($0)." } ?? "There is no newsletter for you."
            let answer = "Welcome, \(name)! You are member number \(members.next()). \(news)"
            return .vml(activeFormsVML(SignUp(answer: answer)))
        }
    }

    static func activeFormsVML(_ signUp: SignUp) -> String {
        #if os(watchOS)
        return watchFormsVML(signUp)
        #elseif os(tvOS)
        return tvFormsVML(signUp)
        #else
        return formsVML(signUp)
        #endif
    }

    /// The controls of the form. Each device has a page of its own around them.
    static func signUpControls(_ signUp: SignUp) -> String {
        #if os(tvOS) || os(watchOS)
        let style = ""
        #else
        let style = #"style="keyboardShortcut(.defaultAction)""#
        #endif
        return """
        <TextField id="signup-name" name="name" value="\(signUpText(signUp.name))" prompt="Name" style="autocorrectionDisabled()" required="true">
            <Text>Name</Text>
        </TextField>
        <Toggle id="signup-news" name="news" value="weekly" isOn="true">
            <Text>Newsletter</Text>
        </Toggle>
        <Text id="signup-answer" style="font(.callout).foregroundStyle(\(signUp.isWrong ? ".red" : ".secondary"))">\(signUpText(signUp.answer ?? "Try the name \u{201C}fyre\u{201D}, too. It is taken."))</Text>
        <Button id="signup-send" type="submit" \(style)>
            <Text>Sign Up</Text>
        </Button>
        <Button id="signup-reset" type="reset">
            <Text>Start Again</Text>
        </Button>
        """
    }

    private static func signUpText(_ text: String) -> String {
        text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing("\"", with: "&quot;")
    }
}

/// How many people have signed up.
private final class SignUpCounter: Sendable {
    private let count = Mutex(0)

    func next() -> Int {
        count.withLock {
            $0 += 1
            return $0
        }
    }
}
