import SwiftUI
import Testing
import FyreCraneMock
import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// An attribute holds data, which a server or a script fills in. Swift stands in a style.
@MainActor
@Suite("Attributes hold plain data", .oneAtATime)
struct PlainAttributeTests {
    /// A page with Swift in an attribute, and what its author reads then
    struct Wrong: CustomTestStringConvertible, Sendable {
        let vml, attribute, needed: String
        var testDescription: String { vml }

        init(_ vml: String, _ attribute: String, _ needed: String) { (self.vml, self.attribute, self.needed) = (vml, attribute, needed) }
    }

    nonisolated private static let words = [
        Wrong("<VStack alignment='.leading'><Text>A</Text></VStack>", "alignment", "leading, center or trailing"),
        Wrong("<HStack alignment='.top'><Text>A</Text></HStack>", "alignment", "top, center, bottom"),
        Wrong("<ZStack alignment='Alignment.topLeading'><Text>A</Text></ZStack>", "alignment", "leading, topTrailing"),
        Wrong("<Grid alignment='.leading'><GridRow><Text>A</Text></GridRow></Grid>", "alignment", "leading, topTrailing"),
        Wrong("<Grid><GridRow alignment='.top'><Text>A</Text></GridRow></Grid>", "alignment", "top, center, bottom"),
        Wrong("<ScrollView><LazyVStack alignment='.leading'><Text>A</Text></LazyVStack></ScrollView>", "alignment", "leading, center or trailing"),
        Wrong("<ScrollView axes='horizontal'><LazyHStack alignment='.top'><Text>A</Text></LazyHStack></ScrollView>", "alignment", "top, center, bottom"),
        Wrong("<ScrollView><LazyVGrid alignment='.leading'><Text>A</Text></LazyVGrid></ScrollView>", "alignment", "leading, center or trailing"),
        Wrong("<ScrollView axes='horizontal'><LazyHGrid alignment='.top'><Text>A</Text></LazyHGrid></ScrollView>", "alignment", "top, center, bottom"),
        Wrong("<Text date='2026-12-27' dateStyle='.time'/>", "dateStyle", "time, date, relative"),
        Wrong("<Text value='Ada Lovelace' format='name' nameStyle='.short'/>", "nameStyle", "abbreviated, short"),
        Wrong("<LabeledContent value='Ada Lovelace' format='name' nameStyle='.short'><Text>Name</Text></LabeledContent>", "nameStyle", "abbreviated, short"),
        Wrong("<TextField value='A' axis='.vertical'/>", "axis", "horizontal or vertical"),
        Wrong("<Color red='1' green='0' blue='0' colorSpace='.displayP3'/>", "colorSpace", "sRGB, sRGBLinear or displayP3"),
        Wrong("<RoundedRectangle cornerRadius='8' cornerStyle='.circular'/>", "cornerStyle", "circular"),
        Wrong("<Button role='.destructive'>Delete</Button>", "role", "destructive, cancel, close or confirm"),
        Wrong("<TabView><Tab title='A' role='.search'><Text>A</Text></Tab></TabView>", "role", "(expected search"),
        Wrong(
            "<NavigationSplitView columnVisibility='.all'><Text template='sidebar'>A</Text><Text template='detail'>B</Text></NavigationSplitView>",
            "columnVisibility", "automatic, all, doubleColumn or detailOnly"
        ),
        Wrong(
            "<NavigationSplitView preferredCompactColumn='.detail'><Text template='sidebar'>A</Text><Text template='detail'>B</Text></NavigationSplitView>",
            "preferredCompactColumn", "sidebar, content or detail"
        ),
        Wrong(
            "<NavigationStack><Text style='toolbar(content: :bar)'>A<ToolbarItem template='bar' placement='.primaryAction'><Text>B</Text></ToolbarItem></Text></NavigationStack>",
            "placement", "primaryAction"
        ),
        Wrong(
            "<NavigationStack><Text style='toolbar(content: :bar)'>A<ToolbarItem template='bar' placement='navigationBarTrailing'><Text>B</Text></ToolbarItem></Text></NavigationStack>",
            "placement", "primaryAction"
        ),
    ]

    nonisolated private static let lists = [
        Wrong("<ScrollView axes='[.horizontal, .vertical]'><Text>A</Text></ScrollView>", "axes", "horizontal, vertical, both with a comma, or all"),
        Wrong("<ScrollView axes='[horizontal, vertical]'><Text>A</Text></ScrollView>", "axes", "horizontal, vertical, both with a comma, or all"),
        Wrong("<ScrollView axis='horizontal'><Text>A</Text></ScrollView>", "axis", "Write axes"),
        Wrong("<ViewThatFits axes='.horizontal'><Text>A</Text></ViewThatFits>", "axes", "horizontal, vertical, both with a comma, or all"),
        Wrong("<ScrollView><LazyVStack pinnedViews='[.sectionHeaders]'><Text>A</Text></LazyVStack></ScrollView>", "pinnedViews", "sectionHeaders, sectionFooters"),
        Wrong("<LinearGradient colors='[.red, .blue]'/>", "colors", "red,#0a84ff"),
        Wrong("<LinearGradient colors='red,.blue'/>", "colors", "red,#0a84ff"),
        Wrong("<LinearGradient colors='red,Color(red: 0, green: 0, blue: 1)'/>", "colors", "red,#0a84ff"),
        Wrong("<LinearGradient colors='red.opacity(0.5),blue'/>", "colors", "red,#0a84ff"),
        Wrong("<LinearGradient colors='[red, blue]'/>", "colors", "red,#0a84ff"),
        Wrong("<LinearGradient gradient='Gradient(colors: [.red, .blue])'/>", "gradient", "Write colors or stops"),
        Wrong("<MeshGradient width='1' height='1' points='[[0, 0]]' colors='red' background='.gray'/>", "background", "red or #0a84ff"),
        Wrong("<MeshGradient width='1' height='1' points='[[0, 0]]' colors='red' colorSpace='.perceptual'/>", "colorSpace", "device or perceptual"),
    ]

    nonisolated private static let json = [
        Wrong("<ScrollView><LazyVGrid columns='adaptive(120)'><Text>A</Text></LazyVGrid></ScrollView>", "columns", #"JSON such as [{"size": "#),
        Wrong("<ScrollView axes='horizontal'><LazyHGrid rows='flexible, flexible'><Text>A</Text></LazyHGrid></ScrollView>", "rows", #"JSON such as [{"size": "#),
        Wrong("<LinearGradient stops='[.init(color: .red, location: 0)]'/>", "stops", #"JSON such as [{"color": "#),
        Wrong("<MeshGradient width='1' height='1' colors='red' bezierPoints='[.init(position: [0, 0])]'/>", "bezierPoints", #"JSON such as [{"position": "#),
    ]

    /// One thing has one name. These are the names of Swift, or a second one.
    nonisolated private static let names = [
        Wrong("<Text dateStart='2026-12-27'/>", "dateStart", "Write date:start and date:end"),
        Wrong("<Text timerIntervalEnd='2026-12-27'/>", "timerIntervalEnd", "Write timerInterval:start and timerInterval:end"),
        Wrong("<ProgressView timerIntervalStart='2026-12-27'/>", "timerIntervalStart", "Write timerInterval:start and timerInterval:end"),
    ]

    #if !os(tvOS)
    nonisolated private static let bounds = [
        Wrong("<Gauge value='5' lowerBound='0'><Text>A</Text></Gauge>", "lowerBound", "Write min and max"),
        Wrong("<Slider value='5' upperBound='10'/>", "upperBound", "Write min and max"),
        Wrong("<Stepper value='5' lowerBound='0'>A</Stepper>", "lowerBound", "Write min and max"),
        Wrong("<DatePicker value='2026-12-27' start='2026-12-01'/>", "start", "Write min and max"),
    ]
    #else
    nonisolated private static let bounds: [Wrong] = []
    #endif

    nonisolated private static let points = [
        Wrong("<LinearGradient colors='red,blue' startPoint='.leading'/>", "startPoint", "topLeading, or 0.5,0"),
        Wrong("<LinearGradient colors='red,blue' endPoint='UnitPoint(x: 1, y: 0)'/>", "endPoint", "topLeading, or 0.5,0"),
        Wrong("<RadialGradient colors='red,blue' center='(0.5, 0)'/>", "center", "topLeading, or 0.5,0"),
        Wrong("<ScrollView scrollPosition='a' scrollPositionAnchor='(x: 0.5, y: 0)'><Text id='a'>A</Text></ScrollView>", "scrollPositionAnchor", "topLeading, or 0.5,0"),
        Wrong("<AngularGradient colors='red,blue' angle='.degrees(45)'/>", "angle", "a number of degrees such as 45"),
        Wrong("<AngularGradient colors='red,blue' startAngle='.zero' endAngle='45'/>", "startAngle", "a number of degrees such as 45"),
    ]

    #if !os(tvOS)
    nonisolated private static let controls = [
        Wrong("<Gauge value='5' in='0...10'><Text>A</Text></Gauge>", "in", "Write min and max"),
        Wrong("<Slider value='5' in='0...10'/>", "in", "Write min and max"),
        Wrong("<Stepper value='5' in='0...10'>A</Stepper>", "in", "Write min and max"),
        Wrong("<DatePicker displayedComponents='[.date]' value='2026-12-27'/>", "displayedComponents", "date, hourAndMinute"),
        Wrong("<DatePicker displayedComponents='.date' value='2026-12-27'/>", "displayedComponents", "date, hourAndMinute"),
    ]
    #else
    nonisolated private static let controls: [Wrong] = []
    #endif

    #if os(macOS) || os(iOS) || os(visionOS)
    nonisolated private static let buttons = [
        Wrong("<PasteButton supportedContentTypes='[.png, .pdf]'/>", "supportedContentTypes", "types such as png,pdf"),
        Wrong("<PasteButton supportedContentTypes='.png'/>", "supportedContentTypes", "types such as png,pdf"),
        Wrong("<SignInWithAppleButton type='.signUp'/>", "type", "signIn, signUp or continue"),
        Wrong("<SignInWithAppleButton requestedScopes='[.fullName, .email]'/>", "requestedScopes", "fullName, email, or both with a comma"),
    ]
    #else
    nonisolated private static let buttons: [Wrong] = []
    #endif

    /// SwiftUI has these words, but not on this system.
    nonisolated private static let elsewhere: [Wrong] = {
        #if os(macOS)
        let place = "topBarLeading", needed = "keyboard"
        #else
        let place = "accessoryBar", needed = "topBarLeading"
        #endif
        let toolbar = "<NavigationStack><Text style='toolbar(content: :bar)'>A<ToolbarItem template='bar' placement='\(place)'><Text>B</Text></ToolbarItem></Text></NavigationStack>"
        var pages = [Wrong(toolbar, "placement", needed)]
        #if !os(tvOS) && !os(watchOS)
        pages.append(Wrong("<DatePicker displayedComponents='hourMinuteAndSecond' value='2026-12-27'/>", "displayedComponents", "date, hourAndMinute"))
        #endif
        return pages
    }()

    nonisolated private static let pages: [Wrong] = [words, lists, json, names, bounds, points, controls, buttons].flatMap { $0 }

    @Test("A word that only another system has is ignored, and the author reads which ones this one has", arguments: elsewhere)
    func wordOfAnotherSystem(page: Wrong) async throws {
        let messages = try await messages(of: page.vml)
        #expect(messages.count == 1, "\(messages)")
        #expect(messages.first?.contains("does not have") == true && messages.first?.contains(page.needed) == true, "\(messages)")
    }

    @Test("Swift in an attribute is ignored, and the author reads the form that counts", arguments: pages)
    func swiftIsIgnored(page: Wrong) async throws {
        let messages = try await messages(of: page.vml)
        #expect(messages.count == 1, "\(messages)")
        #expect(messages.first?.contains("\(page.attribute)=") == true && messages.first?.contains(page.needed) == true, "\(messages)")
    }

    @Test("A style reads data, too: a word for a value, a color of CSS, and a number of degrees", arguments: [
        "", #"<head><style>Text { multilineTextAlignment(attr(align type(<ident>))); foregroundStyle(attr(tint type(<color>))); rotationEffect(attr(turn type(<angle>))); }</style></head>"#,
    ])
    func inAStyle(head: String) async throws {
        let style = head.isEmpty ? #"style="multilineTextAlignment(attr(align type(ident))).foregroundStyle(attr(tint type(color))).rotationEffect(attr(turn type(angle)))""# : ""
        try await expectMatch(#"<vml>\#(head)<body><Text align="trailing" tint="red" turn="45" \#(style)>One and Two</Text></body></vml>"#, size: CGSize(width: 90, height: 90)) {
            Text("One and Two").multilineTextAlignment(.trailing).foregroundStyle(.red).rotationEffect(.degrees(45))
        }
    }

    @Test("A style reads an angle in every unit of CSS, written out and from attr()", arguments: [
        ("180deg", 180.0), ("0.5turn", 180), ("200grad", 180), ("3.141592653589793rad", 180), ("0.25TURN", 90), ("-0.25turn", -90),
    ])
    func angleOfCSS(angle: String, degrees: Double) async throws {
        for element in [
            #"<Image turn="\#(angle)" systemName="arrow.up" style="rotationEffect(attr(turn type(angle)))"/>"#,
            #"<Image systemName="arrow.up" style="rotationEffect(\#(angle))"/>"#,
        ] {
            try await expectMatch("<vml><body>\(element)</body></vml>", size: CGSize(width: 40, height: 40)) {
                Image(systemName: "arrow.up").rotationEffect(.degrees(degrees))
            }
        }
    }

    @Test("A style reads a color as CSS writes it, also with spaces: in a stylesheet, in the element's own style and from attr()", arguments: [
        #"<vml><head><style>Text { foregroundStyle(attr(tint type(color))); }</style></head><body><Text tint="rgb(255 0 0 / 50%)">One</Text></body></vml>"#,
        #"<vml><body><Text tint="rgb(255 0 0 / 50%)" style="foregroundStyle(attr(tint type(color)))">One</Text></body></vml>"#,
        #"<vml><head><style>Text { foregroundStyle(rgb(255 0 0 / 50%)); }</style></head><body><Text>One</Text></body></vml>"#,
        #"<vml><body><Text style="foregroundStyle(hsl(0 100% 50% / 0.5))">One</Text></body></vml>"#,
        #"<vml><body><Text style="foregroundStyle(RGB(255 0 0).opacity(0.5))">One</Text></body></vml>"#,
        #"<vml><body><Text style="foregroundStyle(color(srgb 1 0 0 / 0.5))">One</Text></body></vml>"#,
        #"<vml><body><Text style="foregroundStyle(hsl(1turn, 100%, 50%, 0.5))">One</Text></body></vml>"#,
    ])
    func colorOfCSS(vml: String) async throws {
        try await expectMatch(vml, size: CGSize(width: 90, height: 40)) {
            Text("One").foregroundStyle(Color(red: 1, green: 0, blue: 0, opacity: 0.5))
        }
    }

    @Test("Plain words, lists with commas, points, angles and bounds say the same, without a message", arguments: [
        """
        <VStack alignment="leading">
            <HStack alignment=" firstTextBaseline "><Text dateStyle="relative" date="2026-12-27"/><Text value="Ada Lovelace" format="name" nameStyle="short"/></HStack>
            <ZStack alignment="topLeading"><Color red="1" green="0" blue="0" colorSpace="displayP3"/><RoundedRectangle cornerRadius="8" cornerStyle="circular"/></ZStack>
            <Button role="destructive">Delete</Button>
        </VStack>
        """,
        """
        <ScrollView axes="horizontal, vertical" scrollPosition="a" scrollPositionAnchor="0.5, 0">
            <LazyVStack alignment="trailing" pinnedViews="sectionHeaders,sectionFooters"><Text id="a">A</Text><ViewThatFits axes="all"><Text>B</Text></ViewThatFits></LazyVStack>
        </ScrollView>
        """,
        """
        <VStack>
            <LinearGradient colors="red, #0a84ff, rgb(255, 0, 0), rgb(0 255 0 / 50%)" startPoint="topLeading" endPoint="0.5,1"/>
            <AngularGradient colors="red,blue" center="center" startAngle="-30" endAngle="270.5"/>
            <MeshGradient width="1" height="1" points="[[0, 0]]" colors="red" background="gray" colorSpace="perceptual"/>
            <Gauge value="5" min="0" max="10"><Text>A</Text></Gauge>
            <RadialGradient stops='[{"color": "red", "location": 0}, {"color": "#0a84ff80", "location": 0.5}]'/>
            <LazyVGrid columns='[{"size": {"adaptive": {"minimum": 120}}}]'><Text>A</Text></LazyVGrid>
        </VStack>
        """,
    ])
    func plainForms(vml: String) async throws {
        #expect(try await messages(of: vml) == [])
    }

    /// A name that an element no longer has, and what its author writes instead
    struct OldName: CustomTestStringConvertible, Sendable {
        let vml, tag, attribute, instead: String
        var testDescription: String { vml }

        init(_ vml: String, _ tag: String, _ attribute: String, _ instead: String) {
            (self.vml, self.tag, self.attribute, self.instead) = (vml, tag, attribute, instead)
        }
    }

    #if os(visionOS)
    nonisolated private static let models = [OldName(#"<Model3D named="Rocket" src="/a.usdz"/>"#, "Model3D", #"src="/a.usdz""#, "url")]
    #else
    nonisolated private static let models: [OldName] = []
    #endif

    #if os(tvOS)
    nonisolated private static let notOnTV: [OldName] = []
    #else
    nonisolated private static let notOnTV = [
        OldName(#"<Table selectionMode="single"><TableColumn title="A"/></Table>"#, "Table", #"selectionMode="single""#, listInSelection),
    ]
    #endif

    nonisolated private static let oldNames: [OldName] = models + notOnTV + [
        OldName(#"<ProgressView value="1" max="2"/>"#, "ProgressView", #"max="2""#, "total"),
        OldName(#"<Picker label="Size"><Text>a</Text></Picker>"#, "Picker", #"label="Size""#, "title"),
        OldName(#"<Menu label="More"><Button>A</Button></Menu>"#, "Menu", #"label="More""#, "title"),
        OldName(#"<AsyncImage src="/a.png"/>"#, "AsyncImage", #"src="/a.png""#, "url"),
        OldName(#"<Link href="https://fyre.local/a">A</Link>"#, "Link", #"href="https://fyre.local/a""#, "destination"),
        OldName(#"<Text>A <Link href="https://fyre.local/a">B</Link></Text>"#, "Link", #"href="https://fyre.local/a""#, "destination"),
        OldName(#"<Text content="A"/>"#, "Text", #"content="A""#, "the words in the element, or verbatim"),
        OldName(#"<TabView><Tab tag="a" title="A"><Text>A</Text></Tab></TabView>"#, "Tab", #"tag="a""#, "value"),
        OldName(#"<TabView><TabSection header="B"><Tab title="A"><Text>A</Text></Tab></TabSection></TabView>"#, "TabSection", #"header="B""#, "title"),
        OldName(#"<List selectionMode="multiple"><Text id="a">A</Text></List>"#, "List", #"selectionMode="multiple""#, listInSelection),
        OldName(#"<List allowsMultipleSelection="true"><Text id="a">A</Text></List>"#, "List", #"allowsMultipleSelection="true""#, listInSelection),
        OldName(#"<List multiple="true"><Text id="a">A</Text></List>"#, "List", #"multiple="true""#, listInSelection),
        OldName(#"<RoundedRectangle cornerWidth="4"/>"#, "RoundedRectangle", #"cornerWidth="4""#, "cornerSize"),
        OldName(#"<RoundedRectangle cornerHeight="4"/>"#, "RoundedRectangle", #"cornerHeight="4""#, "cornerSize"),
        OldName(#"<UnevenRoundedRectangle topLeading="4"/>"#, "UnevenRoundedRectangle", #"topLeading="4""#, "topLeadingRadius"),
        OldName(#"<UnevenRoundedRectangle bottomTrailing="4"/>"#, "UnevenRoundedRectangle", #"bottomTrailing="4""#, "bottomTrailingRadius"),
        OldName(#"<UnevenRoundedRectangle cornerRadius="4"/>"#, "UnevenRoundedRectangle", #"cornerRadius="4""#, "topLeadingRadius and the three others"),
    ]

    nonisolated private static let listInSelection = "a list in selection, such as [] or [\"a\"]"

    @Test("Each value has one name, and an element says it to a page with an old one", arguments: oldNames)
    func oneName(old: OldName) async throws {
        #expect(try await messages(of: old.vml) == ["Ignored \(old.attribute), because <\(old.tag)> has no such attribute. Write \(old.instead)."])
    }

    #if os(tvOS)
    nonisolated private static let wrongValuesNotOnTV: [(String, String)] = []
    #else
    nonisolated private static let wrongValuesNotOnTV = [
        (#"<DatePicker readonly="yes"/>"#, #"readonly="yes""#),
        (#"<TextEditor rich="yes"/>"#, #"rich="yes""#),
    ]
    #endif

    @Test("A wrong word or number is in the list of what the author of the page reads", arguments: wrongValuesNotOnTV + [
        (#"<Button role="main">A</Button>"#, #"role="main""#),
        (#"<NavigationSplitView preferredCompactColumn="middle"><Text>A</Text></NavigationSplitView>"#, #"preferredCompactColumn="middle""#),
        (#"<LabeledContent value="Ada Lovelace" format="name" nameStyle="tiny"><Text>A</Text></LabeledContent>"#, #"nameStyle="tiny""#),
        (#"<ScrollView showsIndicators="no"><Text>A</Text></ScrollView>"#, #"showsIndicators="no""#),
        (#"<Menu title="M" primaryAction="yes"><Button>A</Button></Menu>"#, #"primaryAction="yes""#),
        (#"<Image name="star" decorative="yes"/>"#, #"decorative="yes""#),
        (#"<Image systemName="wifi" variableValue="half"/>"#, #"variableValue="half""#),
        (#"<TextField readonly="yes"/>"#, #"readonly="yes""#),
        (#"<AsyncImage image="yes"/>"#, #"image="yes""#),
        (#"<Text hidden="yes">A</Text>"#, #"hidden="yes""#),
        (#"<Text disabled="yes">A</Text>"#, #"disabled="yes""#),
        (#"<Text aria-hidden="yes">A</Text>"#, #"aria-hidden="yes""#),
        (#"<ScrollView axes="horizontal"><LazyHGrid spacing="wide"><Text>A</Text></LazyHGrid></ScrollView>"#, #"spacing="wide""#),
        (#"<Color red="full" green="0" blue="0"/>"#, #"red="full""#),
        (#"<Color white="1" opacity="half"/>"#, #"opacity="half""#),
        (#"<RealityView><Box width="wide"/></RealityView>"#, #"width="wide""#),
        (#"<RealityView><Sphere x="left"/></RealityView>"#, #"x="left""#),
    ])
    func wrongValue(vml: String, attribute: String) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: vml)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        #expect(await waitUntil { session.hasRenderedBody })
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 200))
        let isListed = await waitUntil { window.draw() != nil && session.reports.contains { $0.contains(attribute) } }
        #expect(isListed, "\(session.reports)")
        window.close()
        await engine.shutdown()
    }

    /// What the author of a page reads about its attributes, once the page is on the screen.
    private func messages(of vml: String) async throws -> [String] {
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: vml)
        let engine = FyreEngine(host: host)
        let events = try await captureDiagnostics {
            let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
            #expect(await waitUntil { session.hasRenderedBody })
            let window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 200))
            #expect(await waitUntil { window.hasAppeared && window.draw() != nil })
            window.close()
        }
        await engine.shutdown()
        return events.filter { $0.code == "FYRE-ATTR-001" }.map { "\($0.message) \($0.hint ?? "")" }
    }
}
