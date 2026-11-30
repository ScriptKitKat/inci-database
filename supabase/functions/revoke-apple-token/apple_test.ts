import { strict as assert } from "node:assert";
import { exportPKCS8, generateKeyPair, jwtVerify } from "jose";
import {
  type AppleConfig,
  createClientSecret,
  type Fetch,
  readAppleConfig,
  revokeAppleToken,
} from "./apple.ts";
import { createHandler } from "./handler.ts";

const keys = await generateKeyPair("ES256", { extractable: true });
const config: AppleConfig = {
  teamId: "test-team",
  keyId: "test-key-id",
  privateKey: await exportPKCS8(keys.privateKey),
  clientId: "test.client",
};
const environment: Record<string, string> = {
  APPLE_TEAM_ID: config.teamId,
  APPLE_KEY_ID: config.keyId,
  APPLE_PRIVATE_KEY: config.privateKey,
  APPLE_CLIENT_ID: config.clientId,
  SUPABASE_URL: "https://auth.test.invalid",
  SUPABASE_ANON_KEY: "test-only-public-key",
};
const code = "test-only-code";
const refresh = "test-only-refresh";
const access = "test-only-access";
const authorization = "Bearer test-only-session";

async function verifySecret(secret: string, now: number) {
  const { payload, protectedHeader } = await jwtVerify(secret, keys.publicKey, {
    algorithms: ["ES256"],
    issuer: config.teamId,
    audience: "https://appleid.apple.com",
    subject: config.clientId,
    currentDate: new Date(now * 1000),
  });
  assert.equal(protectedHeader.alg, "ES256");
  assert.equal(protectedHeader.kid, config.keyId);
  assert.equal(payload.iss, config.teamId);
  assert.equal(payload.aud, "https://appleid.apple.com");
  assert.equal(payload.sub, config.clientId);
  assert.equal(payload.iat, now);
  assert.equal(typeof payload.exp, "number");
  assert.ok(payload.exp! > now && payload.exp! <= now + 300);
}

Deno.test("client secret verifies with ephemeral P-256 public key", async () => {
  const now = Math.floor(Date.now() / 1000);
  await verifySecret(await createClientSecret(config, now), now);
});

Deno.test("escaped and padded PKCS#8 PEM is accepted", async () => {
  const now = Math.floor(Date.now() / 1000);
  const escaped = {
    ...config,
    privateKey: `  ${config.privateKey.replaceAll("\n", "\\n")}  `,
  };
  await verifySecret(await createClientSecret(escaped, now), now);
});

type Call = { url: URL; init: RequestInit; form: URLSearchParams };

function appleMock(responses: (() => Response)[]) {
  const calls: Call[] = [];
  const fetcher: Fetch = (input, init = {}) => {
    calls.push({
      url: new URL(String(input)),
      init,
      form: new URLSearchParams(String(init.body)),
    });
    const next = responses.shift();
    if (!next) throw new Error("Unexpected HTTP call");
    return Promise.resolve(next());
  };
  return { calls, fetcher };
}

Deno.test("exchange then revoke prefers refresh token and sends exact forms", async () => {
  const mock = appleMock([
    () => Response.json({ refresh_token: refresh, access_token: access }),
    () => new Response(null, { status: 200 }),
  ]);
  await revokeAppleToken(config, code, mock.fetcher);
  assert.deepEqual(mock.calls.map((call) => call.url.href), [
    "https://appleid.apple.com/auth/token",
    "https://appleid.apple.com/auth/revoke",
  ]);
  for (const { init, form } of mock.calls) {
    assert.equal(init.method, "POST");
    assert.equal(
      new Headers(init.headers).get("Content-Type"),
      "application/x-www-form-urlencoded",
    );
    assert.equal(init.redirect, "error");
    assert.ok(init.signal instanceof AbortSignal);
    assert.equal(form.get("client_id"), config.clientId);
    assert.ok(form.get("client_secret"));
  }
  const [exchange, revoke] = mock.calls;
  assert.ok(exchange.form.get("code") === code);
  assert.equal(exchange.form.get("grant_type"), "authorization_code");
  assert.ok(revoke.form.get("token") === refresh);
  assert.equal(revoke.form.get("token_type_hint"), "refresh_token");
  assert.ok(
    exchange.form.get("client_secret") === revoke.form.get("client_secret"),
  );
  assert.deepEqual([...exchange.form.keys()].sort(), [
    "client_id",
    "client_secret",
    "code",
    "grant_type",
  ]);
  assert.deepEqual([...revoke.form.keys()].sort(), [
    "client_id",
    "client_secret",
    "token",
    "token_type_hint",
  ]);
});

Deno.test("access token fallback uses matching hint", async () => {
  const mock = appleMock([
    () => Response.json({ refresh_token: "  ", access_token: access }),
    () => new Response(null, { status: 200 }),
  ]);
  await revokeAppleToken(config, code, mock.fetcher);
  assert.ok(mock.calls[1].form.get("token") === access);
  assert.equal(mock.calls[1].form.get("token_type_hint"), "access_token");
});

Deno.test("Apple errors, malformed payloads, and missing tokens fail safely", async () => {
  const cases: (() => Response)[][] = [
    [() => Response.json({ error: code }, { status: 400 })],
    [() => new Response("not json")],
    [() => Response.json(null)],
    [() => Response.json({})],
    [() => Response.json({ refresh_token: 123, access_token: " " })],
    [
      () => Response.json({ refresh_token: refresh }),
      () => Response.json({ error: refresh }, { status: 400 }),
    ],
    [
      () => Response.json({ refresh_token: refresh }),
      () => new Response(null, { status: 204 }),
    ],
    [() => {
      throw new Error(code);
    }],
  ];
  for (const responses of cases) {
    await assert.rejects(
      () => revokeAppleToken(config, code, appleMock(responses).fetcher),
      { message: "Apple revocation failed" },
    );
  }
});

Deno.test("blank code never reaches Apple", async () => {
  const mock = appleMock([]);
  for (const value of ["", " ", "\n"]) {
    await assert.rejects(() => revokeAppleToken(config, value, mock.fetcher));
  }
  assert.equal(mock.calls.length, 0);
});

Deno.test("each missing or blank Apple setting fails closed", () => {
  assert.deepEqual(
    Object.keys(readAppleConfig((name) => environment[name])).sort(),
    ["clientId", "keyId", "privateKey", "teamId"],
  );
  for (
    const name of Object.keys(environment).filter((name) =>
      name.startsWith("APPLE_")
    )
  ) {
    for (const value of [undefined, "", "  "]) {
      assert.throws(
        () => readAppleConfig((key) => key === name ? value : environment[key]),
        { message: "Missing configuration" },
      );
    }
  }
});

function request(
  body: unknown = { authorization_code: code },
  method = "POST",
) {
  return new Request("http://localhost/revoke-apple-token", {
    method,
    headers: {
      Authorization: authorization,
      "Content-Type": "application/json",
    },
    ...(method === "POST" ? { body: JSON.stringify(body) } : {}),
  });
}

function authenticated(
  apple: Fetch,
  authResponse = () => Response.json({ id: "test-user" }),
): Fetch {
  return (input, init) => {
    if (new URL(String(input)).hostname === "auth.test.invalid") {
      assert.equal(new URL(String(input)).pathname, "/auth/v1/user");
      assert.ok(
        new Headers(init?.headers).get("Authorization") === authorization,
      );
      assert.ok(
        new Headers(init?.headers).get("apikey") ===
          environment.SUPABASE_ANON_KEY,
      );
      return Promise.resolve(authResponse());
    }
    return apple(input, init);
  };
}

Deno.test("handler rejects invalid bodies without Apple calls", async () => {
  const mock = appleMock([]);
  const handler = createHandler(
    (name) => environment[name],
    authenticated(mock.fetcher),
  );
  for (
    const body of [{}, null, [], { authorization_code: " " }, {
      authorization_code: 1,
    }, { authorizationCode: code }]
  ) {
    const response = await handler(request(body));
    assert.equal(response.status, 400);
    assert.deepEqual(await response.json(), { error: "Invalid request" });
  }
  const invalidJson = new Request("http://localhost", {
    method: "POST",
    headers: { Authorization: authorization },
    body: "{",
  });
  assert.equal((await handler(invalidJson)).status, 400);
  assert.equal(mock.calls.length, 0);
});

Deno.test("handler enforces POST and authenticated user", async () => {
  const mock = appleMock([]);
  const handler = createHandler((name) => environment[name], mock.fetcher);
  for (const method of ["GET", "PUT", "DELETE", "OPTIONS"]) {
    const response = await handler(request(undefined, method));
    assert.equal(response.status, 405);
    assert.equal(response.headers.get("Allow"), "POST");
  }
  for (const header of ["", "Basic invalid", "Bearer", "Bearer one two"]) {
    const req = request();
    req.headers.set("Authorization", header);
    assert.equal((await handler(req)).status, 401);
  }
  for (
    const authResponse of [
      () => new Response(null, { status: 401 }),
      () => new Response(null, { status: 403 }),
      () => Response.json({}),
      () => Response.json({ id: "" }),
    ]
  ) {
    const handler = createHandler(
      (name) => environment[name],
      authenticated(mock.fetcher, authResponse),
    );
    assert.equal((await handler(request())).status, 401);
  }
  assert.equal(mock.calls.length, 0);
});

Deno.test("handler returns only generic errors for config and upstream failures", async () => {
  for (const name of Object.keys(environment)) {
    const mock = appleMock([]);
    const handler = createHandler(
      (key) => key === name ? undefined : environment[key],
      authenticated(mock.fetcher),
    );
    const response = await handler(request());
    assert.equal(response.status, 500);
    assert.deepEqual(await response.json(), { error: "Service unavailable" });
    assert.equal(mock.calls.length, 0);
  }
  for (
    const fetcher of [
      authenticated(
        appleMock([() => new Response(code, { status: 400 })]).fetcher,
      ),
      authenticated(
        appleMock([
          () => Response.json({ refresh_token: refresh }),
          () => new Response(refresh, { status: 400 }),
        ]).fetcher,
      ),
      authenticated(
        appleMock([]).fetcher,
        () => new Response(code, { status: 503 }),
      ),
      authenticated(appleMock([]).fetcher, () => {
        throw new Error(code);
      }),
      authenticated(appleMock([]).fetcher, () => new Response("invalid json")),
    ]
  ) {
    const response = await createHandler((name) => environment[name], fetcher)(
      request(),
    );
    assert.equal(response.status, 502);
    assert.deepEqual(await response.json(), { error: "Service unavailable" });
  }
  const handler = createHandler(
    (name) => name === "APPLE_PRIVATE_KEY" ? "invalid" : environment[name],
    authenticated(appleMock([]).fetcher),
  );
  const response = await handler(request());
  assert.equal(response.status, 502);
  assert.deepEqual(await response.json(), { error: "Service unavailable" });
});

Deno.test("real local HTTP request returns success after mocked Apple revocation", async () => {
  const mock = appleMock([
    () => Response.json({ refresh_token: refresh }),
    () => new Response(null, { status: 200 }),
  ]);
  const server = Deno.serve(
    { hostname: "127.0.0.1", port: 0, onListen() {} },
    createHandler((name) => environment[name], authenticated(mock.fetcher)),
  );
  try {
    const response = await fetch(`http://127.0.0.1:${server.addr.port}`, {
      method: "POST",
      headers: {
        Authorization: authorization,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ authorization_code: code }),
    });
    assert.equal(response.status, 200);
    assert.equal(response.headers.get("Content-Type"), "application/json");
    assert.equal(response.headers.get("Cache-Control"), "no-store");
    assert.deepEqual(await response.json(), { revoked: true });
    assert.equal(mock.calls.length, 2);
  } finally {
    await server.shutdown();
  }
});
