const { defineConfig } = require("@playwright/test");

module.exports = defineConfig({
  testDir: "./tests/visual",
  workers: 1,
  timeout: 120000,
  expect: { timeout: 10000 },
  use: {
    baseURL: "http://127.0.0.1:5501",
    reducedMotion: "reduce",
    trace: "retain-on-failure"
  },
  webServer: {
    command: "python -m http.server 5501 --bind 127.0.0.1",
    url: "http://127.0.0.1:5501",
    reuseExistingServer: true
  },
  projects: [
    { name: "journey", use: { viewport: { width: 1572, height: 1001 } } },
    { name: "insights", use: { viewport: { width: 1672, height: 941 } } },
    { name: "mobile", use: { viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true } }
  ]
});
