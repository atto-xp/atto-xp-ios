#!/usr/bin/env python3
"""Source-wiring regressions for the *production* iOS UIKit drain origin.

Host-only source-policy checks. These cannot prove concurrency safety,
compiled UIKit behavior, or native C callback quiescence.
"""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
ADAPTER = ROOT / "native" / "AttoXPUIKit.swift"
FENCE = ROOT / "native" / "AXPDrainFence.swift"


def require(when: bool, message: str) -> None:
    if not when:
        raise AssertionError(message)


def ordered(source: str, *tokens: str) -> bool:
    offset = 0
    for token in tokens:
        offset = source.find(token, offset)
        if offset < 0:
            return False
        offset += len(token)
    return True


def check_contract(adapter: str, fence: str) -> None:
    require(ordered(adapter,
                    "let callbackOrigin = AXPDrainFence.shared.reserveOrigin()",
                    "adapter.ctx = callbackOrigin.flatMap",
                    "adapter.post_drain = { originCtx, target in",
                    "var status = callbackOrigin == nil ?",
                    "AXPDrainFence.shared.bind(address:",
                    "status = axp_app_start(created)"),
            "reserve a callback identity before adapter registration and guest start")
    require("UnsafeMutableRawPointer(bitPattern: $0)" in adapter,
            "carry non-dereferenced callback identity in C adapter.ctx")
    callback = adapter.split("adapter.post_drain = { originCtx, target in", 1)[1].split(
        "adapter.create_node = createNode", 1)[0]
    require("guard let originCtx, let target" in callback,
            "callback must require both original C context and app pointer")
    require(ordered(callback,
                    "let ticket = AXPDrainFence.shared.ticket(",
                    "address: UInt(bitPattern: target)",
                    "origin: UInt(bitPattern: originCtx)"),
            "callback must use scoped ticket minting, not pointer-only admission")
    require("ticket(address: UInt(bitPattern: target))" not in callback,
            "pointer-only ticket minting was restored")
    require(ordered(adapter, "status = axp_app_start(created)", "if status != AXP_UI_OK",
                    "app = nil", "AXPDrainFence.shared.revoke(address:",
                    "axp_app_close(created)", "axp_app_destroy(created)"),
            "failed-start cleanup must revoke before native close/destroy")
    terminal = adapter.split("func applicationWillTerminate(", 1)[1]
    require(ordered(terminal, "app = nil", "AXPDrainFence.shared.revoke(address:",
                    "axp_app_close(current)", "axp_app_destroy(current)"),
            "terminal cleanup must revoke before native close/destroy")
    require(ordered(fence, "func ticket(address: UInt, origin: UInt)",
                    "activeAddress == address", "UInt64(origin) == activeOrigin"),
            "ticket must atomically authenticate C callback origin")
    require("activeOrigin = 0" in fence.split("func revoke(address: UInt)", 1)[1],
            "revoke must retire callback origin")
    require(ordered(fence, "func reserveOrigin()", "Thread.isMainThread",
                    "nextOrigin < UInt64(UInt.max)", "nextOrigin += 1"),
            "callback origins must be UI-thread allocated and nonwrapping")


class OriginAdapterWiringTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.adapter = ADAPTER.read_text(encoding="utf-8")
        cls.fence = FENCE.read_text(encoding="utf-8")

    def test_production_source_contract(self) -> None:
        check_contract(self.adapter, self.fence)

    def test_source_mutations_are_caught(self) -> None:
        mutations = [
            ("missing-origin-context",
             self.adapter.replace("adapter.ctx = callbackOrigin.flatMap",
                                  "_ = callbackOrigin.flatMap", 1), self.fence),
            ("pointer-instead-of-origin",
             self.adapter.replace("origin: UInt(bitPattern: originCtx)",
                                  "origin: UInt(bitPattern: target)", 1), self.fence),
            ("missing-origin-reservation",
             self.adapter.replace("reserveOrigin()", "ticket(address: 0)", 1),
             self.fence),
            ("revoke-after-native-destroy",
             self.adapter.replace("AXPDrainFence.shared.revoke(address: UInt(bitPattern: current))",
                                  "AXPDrainFence.shared.ticket(address: UInt(bitPattern: current))", 1),
             self.fence),
            ("missing-fence-origin-equality", self.adapter,
             self.fence.replace("UInt64(origin) == activeOrigin", "true", 1)),
        ]
        for name, a, f in mutations:
            with self.subTest(mutant=name):
                self.assertNotEqual((a, f), (self.adapter, self.fence),
                                    f"mutation {name} failed to change the source")
                with self.assertRaises(AssertionError):
                    check_contract(a, f)
                print(f"AXP_IOS_ORIGIN_WIRING_MUTANT_CAUGHT name={name}")


if __name__ == "__main__":
    # unittest.main() raises SystemExit before a trailing PASS witness can run.
    # Emit the witness only after every real test and mutation probe succeeds.
    suite = unittest.defaultTestLoader.loadTestsFromTestCase(OriginAdapterWiringTests)
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    if not result.wasSuccessful():
        raise SystemExit(1)
    print("AXP_IOS_ORIGIN_PRODUCTION_WIRING_SOURCE_PASS")
