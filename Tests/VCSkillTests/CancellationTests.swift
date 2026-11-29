import Foundation
import Testing
import VCCore
import VCSkill

/// 取りやめたときの外部コマンドの後始末（`CommandRunner`）。取りやめの合図そのものは `VCCore`、録音を捨てる側は `VCSpeech` のテスト（同じ名前のスイート）。
@Suite struct CancellationTests {
    /// 取りやめると、コマンドの終わりを、待ち切らずに、止まる。**上限は、ゆるく**：CI は、全テストを 1 つのプロセスで、並行に動かすので、プロセスの起動・終了が、数秒〜十数秒、遅れることがある（実測：10.2 秒・16.1 秒で、「10 秒未満」の検査が、何度も落ちた）。測りたいのは、「取りやめが、効くこと」：100 秒の待ちを、45 秒より前に、やめられればよい。
    @Test func cancelStopsARunningCommandInsteadOfWaitingForItToFinish() async {
        let token = CancelToken()
        let started = Date()
        // 待つ処理と取りやめは、**専用のスレッド**で行う：GCD の共有のスレッドは、CI が、全テストを同じプロセスで動かすと、ほかのテストに塞がれて、取りやめの合図が、遅れた。
        Thread.detachNewThread { Thread.sleep(forTimeInterval: 0.3); token.cancel() }
        let result = await withCheckedContinuation { (c: CheckedContinuation<CommandResult, Never>) in
            Thread.detachNewThread { c.resume(returning: CommandRunner.run(argv: ["sleep", "100"], timeout: 90, cancel: token)) }
        }
        #expect(result.exitCode == 130 && !result.timedOut)
        #expect(Date().timeIntervalSince(started) < 45)   // 100 秒は待たない
    }

    @Test func aCancelledTokenPreventsTheCommandFromStarting() {
        let token = CancelToken()
        token.cancel()
        let result = CommandRunner.run(argv: ["echo", "should-not-run"], cancel: token)
        #expect(result.exitCode == 130 && !result.output.contains("should-not-run"))
    }
}
