import AuthenticationServices
import SwiftUI
import Testing
#if canImport(FyreTestSupport)
import FyreTestSupport
#endif

@MainActor
@Suite("Buttons, links and menus", .oneAtATime)
struct ButtonTests {
    @Test func button() async throws {
        try await expectMatch("<Button>Click Me</Button>") {
            Button("Click Me") {}
        }
    }

    @Test func buttonWithSeveralViews() async throws {
        try await expectMatch("""
        <Button>
            <HStack>
                <Image systemName="circle.fill" />
                <Text>Tap Here</Text>
            </HStack>
        </Button>
        """) {
            Button {} label: {
                HStack {
                    Image(systemName: "circle.fill")
                    Text("Tap Here")
                }
            }
        }
    }

    @Test func disabledButton() async throws {
        try await expectMatch(#"<Button disabled="true">Click Me</Button>"#) {
            Button("Click Me") {}.disabled(true)
        }
    }

    @Test func destructiveButton() async throws {
        try await expectMatch(#"<Button role="destructive" style="buttonStyle(.borderedProminent)">Delete</Button>"#) {
            Button("Delete", role: .destructive) {}.buttonStyle(.borderedProminent)
        }
    }

    @Test func buttonStyles() async throws {
        try await expectMatch("""
        <VStack>
            <Button style="buttonStyle(.automatic)">Automatic</Button>
            <Button style="buttonStyle(.bordered)">Bordered</Button>
            <Button style="buttonStyle(.borderedProminent)">Prominent</Button>
            <Button style="buttonStyle(.borderless)">Borderless</Button>
            <Button style="buttonStyle(.plain)">Plain</Button>
        </VStack>
        """, size: CGSize(width: 500, height: 600)) {
            VStack {
                Button("Automatic") {}.buttonStyle(.automatic)
                Button("Bordered") {}.buttonStyle(.bordered)
                Button("Prominent") {}.buttonStyle(.borderedProminent)
                Button("Borderless") {}.buttonStyle(.borderless)
                Button("Plain") {}.buttonStyle(.plain)
            }
        }
    }

    @Test func renameButton() async throws {
        try await expectMatch("<RenameButton />") {
            RenameButton()
        }
        try await expectMatch(#"<RenameButton style="renameAction(action: rename)" />"#) {
            RenameButton().renameAction {}
        }
    }

    #if os(iOS) || os(visionOS)
    @Test func editButton() async throws {
        try await expectMatch("<EditButton />") {
            EditButton()
        }
    }
    #endif

    @Test func signInWithAppleButton() async throws {
        let size = CGSize(width: 200, height: 44)
        try await expectMatch("<SignInWithAppleButton />", size: size) {
            SignInWithAppleButton { _ in } onCompletion: { _ in }
        }
        try await expectMatch(#"<SignInWithAppleButton type="signUp" />"#, size: size) {
            SignInWithAppleButton(.signUp) { _ in } onCompletion: { _ in }
        }
        try await expectMatch(#"<SignInWithAppleButton type="continue" />"#, size: size) {
            SignInWithAppleButton(.continue) { _ in } onCompletion: { _ in }
        }
        try await expectMatch("""
        <SignInWithAppleButton style="signInWithAppleButtonStyle(.whiteOutline)" />
        """, size: size) {
            SignInWithAppleButton { _ in } onCompletion: { _ in }.signInWithAppleButtonStyle(.whiteOutline)
        }
    }

    // On iOS and tvOS, SwiftUI draws a link like a button.
    @Test func link() async throws {
        try await withKnownIssue("<Link> is a button that opens the page in the app (#22)") {
            try await expectMatch(#"<Link destination="https://apple.com">Hello, world!</Link>"#) {
                Link("Hello, world!", destination: URL(string: "https://apple.com")!)
            }
        } when: {
            isMacOS || isVisionOS
        }
    }

    @Test func linkWithSeveralViews() async throws {
        try await withKnownIssue("<Link> is a button that opens the page in the app (#22)") {
            try await expectMatch("""
            <Link destination="https://apple.com">
                <HStack>
                    <Image systemName="link" />
                    <Text>Click the link</Text>
                </HStack>
            </Link>
            """) {
                Link(destination: URL(string: "https://apple.com")!) {
                    HStack {
                        Image(systemName: "link")
                        Text("Click the link")
                    }
                }
            }
        } when: {
            isMacOS || isVisionOS
        }
    }

    // What an open menu shows, `MenuUITests` checks.
    @Test(arguments: [
        """
        <Menu>
            <Text template="label">Open Menu</Text>
            <Text template="content">Menu Content</Text>
        </Menu>
        """,
        """
        <Menu>
            <Text template="label">Open Menu</Text>
            <Text>Menu Content</Text>
        </Menu>
        """,
    ])
    func menu(vml: String) async throws {
        try await expectMatch(vml) {
            Menu {
                Text("Menu Content")
            } label: {
                Text("Open Menu")
            }
        }
    }
}
