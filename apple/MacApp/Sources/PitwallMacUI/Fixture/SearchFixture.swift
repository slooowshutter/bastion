import Foundation

// Card A923. The texts that the sample workspace "Standings tie-break"
// searches in place of a host: the file of the editor's sample as the editor
// shows it, and the web's other files of the tie-break branch
// (`testing-ui/app/shared/data.ts`, `fileContents`) that the sample lists.

extension Fixture {
    /// Each sample file that has a text, by path.
    static var searchFiles: [String: String] {
        [
            reviewFile: reviewFileText,
            "web/lib/scoring/score-fight.test.ts": """
            import { test } from "node:test";
            import assert from "node:assert/strict";
            import { competitionRank, scoreFight } from "./score-fight";

            test("tied members share a rank", () => {
                assert.equal(competitionRank(9000, [9000, 9000, 4000]), 1);
                assert.equal(competitionRank(4000, [9000, 9000, 4000]), 3);
            });

            test("ties sort by user id", () => {
                const rule = { metric: "steps", goal: null, timeZone: "Europe/Paris", endsAt: "2026-11-14" } as const;
                const rows = scoreFight(
                    [
                        { userId: "rad", username: "rad", steps: 9000, lastSyncDay: null },
                        { userId: "ana", username: "ana", steps: 9000, lastSyncDay: null },
                    ],
                    rule,
                    new Date("2026-11-11T12:00:00Z"),
                );
                assert.deepEqual(rows.map((row) => row.userId), ["ana", "rad"]);
                assert.equal(rows[0].tiedWith, 1);
            });

            """,
            "web/app/api/v1/fights/[id]/standings/route.ts": """
            import { apiRoute } from "@/lib/http";
            import { scoreFight } from "@/lib/scoring/score-fight";
            import { readFight, readMembers } from "@/lib/supabase/queries/fights-supabase-query";

            export const GET = apiRoute(async (request, context: { params: Promise<{ id: string }> }) => {
                const { id } = await context.params;
                const fight = await readFight(id);
                const members = await readMembers(id);
                const standings = scoreFight(members, fight.rule, new Date());

                return Response.json({
                    fightId: fight.id,
                    name: fight.name,
                    standings: standings.map((row) => ({
                        userId: row.userId,
                        steps: row.currentValue,
                        rank: row.rank,
                        tied: row.tiedWith > 0,
                    })),
                });
            });

            """,
            "web/lib/scoring/civil-day.ts": """
            const formatters = new Map<string, Intl.DateTimeFormat>();

            // The day a person sees on their own phone, not the UTC day.
            export function civilDayKey(date: Date, timeZone: string): string {
                let formatter = formatters.get(timeZone);
                if (!formatter) {
                    formatter = new Intl.DateTimeFormat("en-CA", {
                        timeZone,
                        year: "numeric",
                        month: "2-digit",
                        day: "2-digit",
                    });
                    formatters.set(timeZone, formatter);
                }
                return formatter.format(date);
            }

            """,
            "web/lib/types/database.ts": """
            export type OutcomeRule = {
                metric: "steps";
                goal: number | null;
                timeZone: string;
                endsAt: string;
            };

            export type FightMember = {
                userId: string;
                username: string;
                steps: number;
                lastSyncDay: string | null;
            };

            export type FightRow = {
                id: string;
                name: string | null;
                loserAction: string | null;
                createdAt: string;
                rule: OutcomeRule;
            };

            """,
            "web/lib/http.ts": """
            export class ApiError extends Error {
                constructor(
                    readonly status: number,
                    message: string,
                ) {
                    super(message);
                }
            }

            export function apiRoute<C>(handler: (request: Request, context: C) => Promise<Response>) {
                return async (request: Request, context: C) => {
                    try {
                        return await handler(request, context);
                    } catch (error) {
                        if (error instanceof ApiError) {
                            return Response.json({ error: error.message }, { status: error.status });
                        }
                        throw error;
                    }
                };
            }

            """,
            "web/package.json": """
            {
                "name": "fitfight-web",
                "private": true,
                "scripts": {
                    "dev": "next dev --hostname 0.0.0.0",
                    "test": "tsx --test lib/**/*.test.ts",
                    "typecheck": "tsc --noEmit"
                }
            }

            """,
            "AGENTS.md": """
            # FitFight for agents

            Read this first, then docs/.

            ## Hard rules

            - Never open a pull request unless Marc asks for one.
            - Never delete data.
            - Design tokens live in docs/design/source/tokens.json.

            """,
        ]
    }
}
