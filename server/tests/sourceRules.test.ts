import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

import {
  doesSourceDependOnSource,
  getAliasRootSource,
  getBlockingSource,
  getDisplaySourceName,
  getEffectiveActive,
  getRelationshipLabel,
  getSourceByServiceName,
} from "../../src/lib/sourceGraph";
import type { Source } from "../../src/lib/types";

type FixtureSource = {
  id: string;
  name: string;
  type?: "streaming" | "ota";
  networkName?: string;
  aliasForSourceId?: string;
  providedBySourceId?: string;
  isActive?: boolean;
  suspendedAt?: number;
};

type ExpectedSource = {
  root: string;
  active: boolean;
  label: string | null;
  dependsOn: string[];
};

type ExpectedService = {
  service: string | null;
  display: string;
  suspended: boolean;
  suspendedSince: number | null;
};

type Fixture = {
  cases: Array<{
    id: string;
    sources: FixtureSource[];
    expected: { sources: Record<string, ExpectedSource>; services: ExpectedService[] };
  }>;
};

const fixture = JSON.parse(
  readFileSync(new URL("../../test/fixtures/source-rules.json", import.meta.url), "utf8"),
) as Fixture;

function asSource(input: FixtureSource): Source {
  return {
    id: input.id,
    name: input.name,
    type: input.type ?? "streaming",
    isActive: input.isActive === false ? 0 : 1,
    networkName: input.networkName ?? null,
    aliasForSourceId: input.aliasForSourceId ?? null,
    providedBySourceId: input.providedBySourceId ?? null,
    suspendedAt: input.suspendedAt ?? null,
  };
}

for (const fixtureCase of fixture.cases) {
  const sources = fixtureCase.sources.map(asSource);

  test(`source rules fixture: ${fixtureCase.id} (sources)`, () => {
    // Every source in the case needs an expectation, so a new source
    // cannot slip in untested.
    const actual: Record<string, ExpectedSource> = {};
    for (const source of sources) {
      actual[source.id] = {
        root: getAliasRootSource(source, sources).id,
        active: getEffectiveActive(source, sources),
        label: getRelationshipLabel(source, sources),
        dependsOn: sources
          .filter((target) => doesSourceDependOnSource(source, target.id, sources))
          .map((target) => target.id)
          .sort(),
      };
    }
    assert.deepEqual(actual, fixtureCase.expected.sources);
  });

  test(`source rules fixture: ${fixtureCase.id} (services)`, () => {
    for (const expected of fixtureCase.expected.services) {
      const direct = getSourceByServiceName(sources, expected.service);
      const blocking = direct ? getBlockingSource(direct, sources) : null;
      assert.deepEqual(
        {
          service: expected.service,
          display: getDisplaySourceName(expected.service, sources),
          suspended: blocking !== null,
          suspendedSince: blocking?.suspendedAt ?? null,
        },
        expected,
      );
    }
  });
}
