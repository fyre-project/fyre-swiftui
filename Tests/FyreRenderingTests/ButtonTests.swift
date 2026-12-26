import AuthenticationServices
import SwiftUI
import Testing
#if SWIFT_PACKAGE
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

    @Test("A button with a role and nothing in it has the label that the system gives the role", arguments: [
        "close", "confirm", "cancel", "destructive",
    ])
    func buttonWithOnlyARole(role: String) async throws {
        let roles: [String: ButtonRole] = [
            "close": .close, "confirm": .confirm, "cancel": .cancel, "destructive": .destructive,
        ]
        let expected = try #require(roles[role])
        try await expectMatch("<Button role='\(role)' />") {
            Button(role: expected) {}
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

    #if os(macOS)
    @Test func helpAndSettingsLinks() async throws {
        try await expectMatch(#"<HelpLink destination="https://fyre.dev/help" />"#) {
            HelpLink(destination: URL(string: "https://fyre.dev/help")!)
        }
        try await expectMatch(#"<HelpLink anchor="start" />"#) {
            HelpLink(anchor: "start")
        }
        try await expectMatch(#"<HelpLink anchor="start" book="Manual" />"#) {
            HelpLink(anchor: "start", book: "Manual")
        }
        try await expectMatch("<SettingsLink />") {
            SettingsLink()
        }
        try await expectMatch("<SettingsLink>Preferences</SettingsLink>") {
            SettingsLink { Text("Preferences") }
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

    @Test func link() async throws {
        try await expectMatch(#"<Link destination="https://apple.com">Hello, world!</Link>"#) {
            Link("Hello, world!", destination: URL(string: "https://apple.com")!)
        }
    }

    @Test func linkWithSeveralViews() async throws {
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
        // On tvOS, a label that has to wrap can move the button, and by how much depends on the type of the label.
        try await expectMatch(vml, size: CGSize(width: 480, height: 240)) {
            Menu {
                Text("Menu Content")
            } label: {
                Text("Open Menu")
            }
        }
    }
}
