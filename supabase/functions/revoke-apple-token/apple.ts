import { importPKCS8, SignJWT } from "jose";

export type ReadEnvironment = (name: string) => string | undefined;
export type Fetch = typeof fetch;

export type AppleConfig = {
  teamId: string;
  keyId: string;
  privateKey: string;
  clientId: string;
};

function required(read: ReadEnvironment, name: string): string {
  const value = read(name)?.trim();
  if (!value) throw new Error("Missing configuration");
  return value;
}

export function readAppleConfig(read: ReadEnvironment): AppleConfig {
  return {
    teamId: required(read, "APPLE_TEAM_ID"),
    keyId: required(read, "APPLE_KEY_ID"),
    privateKey: required(read, "APPLE_PRIVATE_KEY"),
    clientId: required(read, "APPLE_CLIENT_ID"),
  };
}

export function normalizePrivateKey(pem: string): string {
  return pem.trim().replaceAll("\\n", "\n");
}

export async function createClientSecret(
  config: AppleConfig,
  now = Math.floor(Date.now() / 1000),
): Promise<string> {
  try {
    const key = await importPKCS8(
      normalizePrivateKey(config.privateKey),
      "ES256",
    );
    return await new SignJWT({})
      .setProtectedHeader({ alg: "ES256", kid: config.keyId })
      .setIssuer(config.teamId)
      .setIssuedAt(now)
      .setExpirationTime(now + 300)
      .setAudience("https://appleid.apple.com")
      .setSubject(config.clientId)
      .sign(key);
  } catch {
    throw new Error("Apple signing failed");
  }
}

function nonBlank(value: unknown): value is string {
  return typeof value === "string" && value.trim().length > 0;
}

export async function revokeAppleToken(
  config: AppleConfig,
  authorizationCode: string,
  fetcher: Fetch,
): Promise<void> {
  if (!nonBlank(authorizationCode)) {
    throw new Error("Missing authorization code");
  }
  try {
    const clientSecret = await createClientSecret(config);
    const post = (path: string, fields: Record<string, string>) =>
      fetcher(`https://appleid.apple.com/auth/${path}`, {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({
          client_id: config.clientId,
          client_secret: clientSecret,
          ...fields,
        }),
        redirect: "error",
        signal: AbortSignal.timeout(10_000),
      });

    const exchange = await post("token", {
      code: authorizationCode,
      grant_type: "authorization_code",
    });
    if (!exchange.ok) throw new Error();
    const payload: unknown = await exchange.json();
    if (!payload || typeof payload !== "object") throw new Error();
    const tokens = payload as Record<string, unknown>;
    const hint = nonBlank(tokens.refresh_token)
      ? "refresh_token"
      : "access_token";
    const token = tokens[hint];
    if (!nonBlank(token)) throw new Error();

    const revoked = await post("revoke", { token, token_type_hint: hint });
    if (revoked.status !== 200) throw new Error();
  } catch {
    throw new Error("Apple revocation failed");
  }
}
