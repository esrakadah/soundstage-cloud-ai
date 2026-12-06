"""Unit-cost and live latency comparator: Gemma on Cloud Run vs. Gemini API."""

from __future__ import annotations

import argparse
import asyncio
import json
from dataclasses import asdict, dataclass
from typing import Any

from soundstage_adk.router import GemmaCloudRunClient

# Reference Cloud Run request-billed rates (USD). Adjust flags for regional billing.
VCPU_SEC_USD = 0.00002400
GIB_SEC_USD = 0.00000250
L4_GPU_SEC_USD = 0.00018700
REQUEST_PER_MILLION_USD = 0.40


@dataclass(frozen=True)
class ServingProfile:
    """Cost and throughput parameters for one serving option."""

    name: str
    avg_latency_s: float
    vcpu: float
    memory_gib: float
    gpus: int
    concurrency: int
    api_token_cost_per_1k_usd: float

    def compute_cost_per_1k_usd(self) -> float:
        if self.vcpu == 0.0 and self.memory_gib == 0.0 and self.gpus == 0:
            return 0.0
        active_sec_per_req = self.avg_latency_s / max(1, self.concurrency)
        compute_per_req = (
            active_sec_per_req * self.vcpu * VCPU_SEC_USD
            + active_sec_per_req * self.memory_gib * GIB_SEC_USD
            + active_sec_per_req * self.gpus * L4_GPU_SEC_USD
            + (REQUEST_PER_MILLION_USD / 1_000_000.0)
        )
        return round(compute_per_req * 1000.0, 4)

    def total_cost_per_1k_usd(self) -> float:
        return round(self.compute_cost_per_1k_usd() + self.api_token_cost_per_1k_usd, 4)


def default_profiles() -> list[ServingProfile]:
    """Returns transparent baseline profiles for Gemma Cloud Run vs. Vertex Gemini."""
    return [
        ServingProfile(
            name="Gemma 3 4B (Cloud Run L4 GPU, c=4)",
            avg_latency_s=0.45,
            vcpu=4.0,
            memory_gib=16.0,
            gpus=1,
            concurrency=4,
            api_token_cost_per_1k_usd=0.0,
        ),
        ServingProfile(
            name="Gemma 3 4B (Cloud Run 4 vCPU, c=1)",
            avg_latency_s=2.40,
            vcpu=4.0,
            memory_gib=8.0,
            gpus=0,
            concurrency=1,
            api_token_cost_per_1k_usd=0.0,
        ),
        ServingProfile(
            name="Gemini 3.8 Flash (Vertex AI API)",
            avg_latency_s=0.85,
            vcpu=0.0,
            memory_gib=0.0,
            gpus=0,
            concurrency=1,
            api_token_cost_per_1k_usd=0.35,
        ),
    ]


async def probe_gemma_endpoint(url: str, *, bearer_token: str | None = None, runs: int = 3) -> dict[str, Any]:
    client = GemmaCloudRunClient(url, bearer_token=bearer_token)
    latencies: list[float] = []
    tokens: list[int] = []
    for _ in range(runs):
        reply = await client.generate(
            "Summarize this vocal take note in one sentence: Take 2 chorus aligned at -115 ms with 0.96 confidence."
        )
        latencies.append(reply.latency_ms)
        tokens.append(reply.eval_tokens)
    sorted_lat = sorted(latencies)
    return {
        "url": url,
        "runs": runs,
        "minMs": sorted_lat[0],
        "p50Ms": sorted_lat[len(sorted_lat) // 2],
        "maxMs": sorted_lat[-1],
        "avgTokens": sum(tokens) / max(1, len(tokens)),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="Benchmark Gemma on Cloud Run vs. Gemini API unit economics.")
    parser.add_argument("--dry-run", action="store_true", help="Print modeled comparison table without network calls.")
    parser.add_argument("--gemma-url", type=str, default=None, help="Live Cloud Run Ollama endpoint URL to probe.")
    parser.add_argument("--bearer-token", type=str, default=None, help="Cloud Run identity token.")
    parser.add_argument("--out-json", type=str, default=None, help="Optional output JSON report path.")
    args = parser.parse_args()

    profiles = default_profiles()
    print("| Serving Profile | Latency (s) | Concurrency | Compute / 1k | Token Fee / 1k | Total / 1k (USD) |")
    print("|---|---:|---:|---:|---:|---:|")
    for profile in profiles:
        print(
            f"| {profile.name} | `{profile.avg_latency_s:.2f}` | `{profile.concurrency}` | "
            f"`${profile.compute_cost_per_1k_usd():.4f}` | `${profile.api_token_cost_per_1k_usd:.4f}` | "
            f"`${profile.total_cost_per_1k_usd():.4f}` |"
        )

    report: dict[str, Any] = {
        "profiles": [
            {
                **asdict(profile),
                "computeCostPer1kUsd": profile.compute_cost_per_1k_usd(),
                "totalCostPer1kUsd": profile.total_cost_per_1k_usd(),
            }
            for profile in profiles
        ]
    }

    if args.gemma_url and not args.dry_run:
        live = asyncio.run(probe_gemma_endpoint(args.gemma_url, bearer_token=args.bearer_token))
        report["liveGemmaProbe"] = live
        print(f"\nLive Gemma probe p50: {live['p50Ms']:.2f} ms (avg tokens: {live['avgTokens']:.1f})")

    if args.out_json:
        with open(args.out_json, "w", encoding="utf-8") as handle:
            json.dump(report, handle, indent=2)
            handle.write("\n")


if __name__ == "__main__":
    main()
