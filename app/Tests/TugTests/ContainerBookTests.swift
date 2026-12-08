import Foundation
import Testing
@testable import Tug

struct ContainerBookTests {
    @Test func `docker run --rm leaves nothing behind, even when its details arrive after it is gone`() {
        var book = ContainerBook()
        book.replace(with: [container("db", state: .running)])
        _ = book.takeNeedingDetails()

        book.apply(event("job", "create", ["name": "gui-job", "image": "alpine", "com.docker.compose.project": "shop"]))
        #expect(book.byID["job"]?.name == "gui-job")
        #expect(book.byID["job"]?.project == "shop")
        book.apply(event("job", "start"))
        #expect(book.byID["job"]?.state == .running)
        let asked = book.takeNeedingDetails()
        book.apply(event("job", "die", ["exitCode": "3"]))
        #expect(book.byID["job"]?.state == .exited(code: 3))
        book.apply(event("job", "destroy"))

        for id in asked { book.update(id, with: container(id, state: .running)) }
        book.apply(event("job", "start"))
        #expect(book.containers.map(\.id) == ["db"])
        #expect(book.takeNeedingDetails().isEmpty)
    }

    @Test func `a long burst of short lived containers settles on the ones still there`() {
        var book = ContainerBook()
        book.replace(with: [])
        for number in 0..<200 {
            let id = "run\(number)"
            for action in ["create", "start", "exec_create: sh", "health_status: healthy", "die", "destroy"] {
                book.apply(event(id, action, ["name": id, "exitCode": "0"]))
            }
        }
        book.apply(event("keeper", "create", ["name": "keeper"]))
        book.apply(event("keeper", "start"))
        #expect(book.containers.map(\.id) == ["keeper"])
        #expect(book.takeNeedingDetails() == ["keeper"])
    }

    @Test func `a container the list missed is learned from its first event, and one gone from the engine is dropped`() {
        var book = ContainerBook()
        book.replace(with: [container("old", state: .running)])
        _ = book.takeNeedingDetails()

        book.apply(event("late", "start"))
        #expect(book.takeNeedingDetails() == ["late"])
        book.update("late", with: container("late", state: .running))
        book.update("old", with: nil)
        #expect(book.containers.map(\.id) == ["late"])
    }

    @Test func `exec and health events do not cost a details fetch`() {
        var book = ContainerBook()
        book.replace(with: [container("db", state: .running)])
        _ = book.takeNeedingDetails()
        for action in ["exec_create: pg_isready", "exec_start: pg_isready", "exec_die", "health_status: healthy", "attach", "resize", "kill"] {
            book.apply(event("db", action))
        }
        #expect(book.takeNeedingDetails().isEmpty)
        #expect(book.byID["db"]?.state == .running)
    }

    private func event(_ id: String, _ action: String, _ attributes: [String: String] = [:]) -> ContainerEvent {
        ContainerEvent(id: id, action: action, attributes: attributes)
    }

    private func container(_ id: String, state: ContainerState) -> Container {
        Container(id: id, name: id, image: "alpine", project: nil, state: state, ports: [], clock: .followsMac, platform: .arm64,
                  command: "", mounts: [], environment: [], labels: [:], memoryLimit: 0, created: .now)
    }
}
