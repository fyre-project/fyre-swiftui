import FyreBridge

/// Everything that the client says about scroll views from now on.
@MainActor
public final class ScrollReports {
    public enum Report: Equatable {
        case position(of: FyreNodeID, offsetY: Double, isFromUser: Bool)
        case firstRow(of: FyreNodeID, FyreNodeID?)
    }

    public private(set) var all: [Report] = []

    public init(to geometry: GeometrySnapshot) {
        geometry.onReport { [weak self] in
            let report: Report
            switch $0 {
            case .scroll(let id, let metrics, let isFromUser):
                report = .position(of: id, offsetY: metrics.offsetY, isFromUser: isFromUser)
            case .firstRow(let row, let scrollView):
                report = .firstRow(of: scrollView, row)
            default:
                return
            }
            MainActor.assumeIsolated { self?.all.append(report) }
        }
    }
}
