import Foundation

/// Dalın açık pull request'i ve CI denetimlerinin özeti.
struct PullRequestStatus: Equatable, Sendable {
    var number: Int
    var url: String
    var state: String
    var passed = 0
    var failed = 0
    var pending = 0

    var checksLabel: String {
        if failed > 0 { return String(localized: "\(failed) denetim başarısız") }
        if pending > 0 { return String(localized: "\(pending) denetim sürüyor") }
        if passed > 0 { return String(localized: "\(passed) denetim geçti") }
        return String(localized: "denetim yok")
    }
}

/// GitHub işlemleri kullanıcının kendi `gh` aracıyla ve onun girişiyle yapılır; uygulama anahtar tutmaz.
enum GitHubService {
    /// Geçerli dalın pull request'i; yoksa, `gh` kurulu değilse ya da giriş yapılmamışsa `nil`.
    static func pullRequest(in directory: String) async -> PullRequestStatus? {
        let output = await GitService.run(tool: "gh", ["pr", "view", "--json", "number,url,state,statusCheckRollup"], in: directory)
        return output.ok ? parse(output.stdout) : nil
    }

    static func parse(_ json: String) -> PullRequestStatus? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let number = object["number"] as? Int, let url = object["url"] as? String else { return nil }
        var status = PullRequestStatus(number: number, url: url, state: object["state"] as? String ?? "")
        for check in object["statusCheckRollup"] as? [[String: Any]] ?? [] {
            // Check run: status + conclusion; commit status: state.
            let conclusion = ((check["conclusion"] as? String) ?? "").uppercased()
            let state = ((check["state"] as? String) ?? "").uppercased()
            let running = ((check["status"] as? String) ?? "COMPLETED").uppercased() != "COMPLETED"
            if running || state == "PENDING" || state == "EXPECTED" {
                status.pending += 1
            } else if ["SUCCESS", "NEUTRAL", "SKIPPED"].contains(conclusion) || state == "SUCCESS" {
                status.passed += 1
            } else if conclusion.isEmpty && state.isEmpty {
                status.pending += 1
            } else {
                status.failed += 1
            }
        }
        return status
    }

    /// Dalı `origin`e gönderir (zorlamadan) ve pull request açar; adresini döner.
    static func createPullRequest(title: String, body: String, branch: String, in directory: String) async throws(GitFailure) -> String {
        try GitService.check(await GitService.runRemote(["push", "-u", "origin", branch], in: directory))
        let output = await GitService.run(tool: "gh", ["pr", "create", "--title", title, "--body", body], in: directory)
        guard output.ok else {
            let text = (output.stderr.isEmpty ? output.stdout : output.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
            throw GitFailure(message: output.status == 127 || text.contains("No such file")
                ? String(localized: "GitHub komut satırı aracı (gh) bulunamadı. Dal gönderildi; `brew install gh` ve `gh auth login` sonrasında yeniden dene.")
                : String(localized: "Dal gönderildi ama pull request açılamadı: \(text)"))
        }
        return output.stdout.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
    }
}
