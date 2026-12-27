import { beforeEach, expect, it, vi } from "vitest";
import { NextRequest } from "next/server";
import { middleware } from "./middleware";

const mocks = vi.hoisted(() => ({
  createServerClient: vi.fn(),
  getSession: vi.fn(),
  getUser: vi.fn(),
}));
vi.mock("@supabase/ssr", () => ({
  createServerClient: mocks.createServerClient,
}));

beforeEach(() => {
  vi.clearAllMocks();
  mocks.createServerClient.mockReturnValue({
    auth: { getSession: mocks.getSession, getUser: mocks.getUser },
  });
});

it("refreshes cookies without adding a user validation roundtrip before the server curator gate", async () => {
  mocks.getSession.mockImplementation(async () => {
    const options = mocks.createServerClient.mock.calls[0][2];
    options.cookies.setAll([
      {
        name: "refreshed",
        value: "token",
        options: { httpOnly: true, path: "/" },
      },
    ]);
    return { data: { session: null }, error: null };
  });
  const request = new NextRequest("http://localhost/brands");
  const response = await middleware(request);
  expect(mocks.getSession).toHaveBeenCalledOnce();
  expect(mocks.getUser).not.toHaveBeenCalled();
  expect(request.cookies.get("refreshed")?.value).toBe("token");
  expect(response.cookies.get("refreshed")).toMatchObject({
    value: "token",
    httpOnly: true,
    path: "/",
  });
});
