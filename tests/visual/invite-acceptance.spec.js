const { test, expect } = require("@playwright/test");

async function mockAuth(page, { session = true, active = true } = {}) {
  await page.addInitScript(() => {
    window.__updatedPassword = null;
    window.setTimeout = callback => {
      window.__pendingRedirect = callback;
      return 1;
    };
  });

  await page.route("https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2", route => route.abort());
  await page.route("**/assets/js/core/supabase-client.js", route => route.fulfill({
    status: 200,
    contentType: "application/javascript",
    body: ""
  }));
  await page.route("**/assets/js/core/auth-manager.js", route => {
    const sessionValue = session
      ? '{ user: { id: "user-test-001", email: "approved@example.com" } }'
      : "null";
    const body = [
      "window.FollowTrackAuth = {",
      "  init: async () => ({ data: { session: " + sessionValue + " }, error: null }),",
      "  signOut: async () => ({ error: null }),",
      "  client: {",
      "    rpc: async () => ({ data: { is_active: " + String(active) + " }, error: null }),",
      "    auth: {",
      "      updateUser: async ({ password }) => { window.__updatedPassword = password; return { error: null }; }",
      "    }",
      "  }",
      "};"
    ].join("\n");
    return route.fulfill({ status: 200, contentType: "application/javascript", body });
  });
}

test("approved invite sets a password only after an active session is verified", async ({ page }) => {
  await mockAuth(page, { session: true, active: true });
  await page.goto("/pages/auth/invite.html");

  const form = page.locator("[data-invite-form]");
  await expect(form).toBeVisible();
  await expect(page.locator("[data-invite-description]")).toContainText("approved@example.com");

  await form.locator('[name="password"]').fill("A-strong-password-2026!");
  await form.locator('[name="confirm_password"]').fill("A-strong-password-2026!");
  await form.locator('[type="submit"]').click();

  await expect(page.locator("[data-invite-status]")).toContainText("Account setup complete");
  await expect.poll(() => page.evaluate(() => window.__updatedPassword))
    .toBe("A-strong-password-2026!");
  await expect(form).toBeHidden();
});

test("expired invite does not show the password form", async ({ page }) => {
  await mockAuth(page, { session: false });
  await page.goto("/pages/auth/invite.html");

  await expect(page.locator("[data-invite-form]")).toBeHidden();
  await expect(page.locator("[data-invite-status]"))
    .toContainText("invalid, expired, or already used");
  await expect(page.locator("[data-invite-login]")).toBeVisible();
});

test("blocked account cannot complete invite acceptance", async ({ page }) => {
  await mockAuth(page, { session: true, active: false });
  await page.goto("/pages/auth/invite.html");

  await expect(page.locator("[data-invite-form]")).toBeHidden();
  await expect(page.locator("[data-invite-status]"))
    .toContainText("This account is not active");
});
