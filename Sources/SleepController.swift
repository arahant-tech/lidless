import AppKit

/// `pmset disablesleep` 으로 뚜껑 닫힘(clamshell) 잠자기까지 막는다.
/// root 권한이 필요하므로, 최초 1회 sudoers 규칙을 등록해 이 명령 두 개만 비밀번호 없이 실행한다.
enum SleepController {
    static let pmset = "/usr/bin/pmset"
    static let sudo = "/usr/bin/sudo"
    /// sudoers.d 파일 이름에는 '.' 이 들어가면 무시되므로 확장자를 붙이지 않는다
    static let rulePath = "/etc/sudoers.d/lidless"

    enum SetupError: LocalizedError {
        case cancelled
        case unsupportedUserName(String)
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .cancelled: return "취소했습니다."
            case .unsupportedUserName(let name): return "사용자 이름(\(name))에 지원하지 않는 문자가 있습니다."
            case .failed(let message): return message
            }
        }
    }

    /// 현재 시스템에 disablesleep 이 켜져 있는지. 꺼져 있으면 pmset -g 에 줄 자체가 나오지 않는다.
    static func isSleepDisabled() -> Bool {
        let output = run(pmset, ["-g"]).output
        for line in output.split(separator: "\n") {
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if fields.first == "SleepDisabled" { return fields.last == "1" }
        }
        return false
    }

    @discardableResult
    static func setSleepDisabled(_ disabled: Bool) -> Bool {
        run(sudo, ["-n", pmset, "-a", "disablesleep", disabled ? "1" : "0"]).status == 0
    }

    /// sudoers 규칙이 실제로 적용되어 있는지 sudo 에게 직접 물어본다.
    static func isPermissionInstalled() -> Bool {
        run(sudo, ["-n", "-l", pmset, "-a", "disablesleep", "1"]).status == 0
    }

    static func installPermission() throws {
        let user = NSUserName()
        guard user.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else {
            throw SetupError.unsupportedUserName(user)
        }

        let rule = "\(user) ALL=(root) NOPASSWD: \(pmset) -a disablesleep 0, \(pmset) -a disablesleep 1"
        // visudo 로 문법을 검사한 뒤에만 설치한다. 잘못된 sudoers 파일은 sudo 전체를 망가뜨릴 수 있다.
        let shell = [
            "TMP=$(/usr/bin/mktemp /tmp/lidless.XXXXXX) || exit 1",
            "printf '%s\\n' '\(rule)' > \"$TMP\"",
            "if /usr/sbin/visudo -cf \"$TMP\" >/dev/null; then /usr/bin/install -m 0440 -o root -g wheel \"$TMP\" \(rulePath); rc=$?; else rc=1; fi",
            "/bin/rm -f \"$TMP\"",
            "exit $rc",
        ].joined(separator: "; ")

        let escaped = shell
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = """
        do shell script "\(escaped)" with administrator privileges with prompt "Lidless가 뚜껑을 닫아도 잠들지 않게 하는 권한을 한 번만 등록합니다."
        """

        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            if (error[NSAppleScript.errorNumber] as? Int) == -128 { throw SetupError.cancelled }
            let message = error[NSAppleScript.errorMessage] as? String ?? "알 수 없는 오류"
            throw SetupError.failed("권한 등록에 실패했습니다: \(message)")
        }
        guard isPermissionInstalled() else {
            throw SetupError.failed("규칙은 설치했지만 sudo 가 인식하지 못했습니다. /etc/sudoers 에 sudoers.d 포함 설정이 있는지 확인해 주세요.")
        }
    }

    private static func run(_ path: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return (-1, error.localizedDescription)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
