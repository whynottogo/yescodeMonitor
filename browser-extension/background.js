const CAPTURE_TARGETS = [
  {
    matchPrefix: 'https://codex-for.me/web/api/v1/users/summary',
    bridgeURL: 'http://127.0.0.1:43827/capture'
  },
  {
    matchPrefix: 'https://api.yescode.cloud/api/v1/subscriptions/active',
    bridgeURL: 'http://127.0.0.1:43828/capture'
  }
];

const TARGET_URLS = CAPTURE_TARGETS.map((target) => `${target.matchPrefix}*`);
const lastCaptureKeys = new Map();

chrome.webRequest.onBeforeSendHeaders.addListener(
  async (details) => {
    const header = (details.requestHeaders || []).find(
      (item) => item && item.name && item.name.toLowerCase() === 'authorization'
    );

    const authorization = header && typeof header.value === 'string' ? header.value.trim() : '';
    const target = CAPTURE_TARGETS.find((item) => details.url.startsWith(item.matchPrefix));
    if (!authorization || !target) {
      return;
    }

    const captureKey = `${details.url}::${authorization}`;
    if (lastCaptureKeys.get(target.bridgeURL) === captureKey) {
      return;
    }

    lastCaptureKeys.set(target.bridgeURL, captureKey);

    try {
      await fetch(target.bridgeURL, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json'
        },
        body: JSON.stringify({
          authorization,
          source: 'chromium-extension',
          requestURL: details.url,
          capturedAt: new Date().toISOString()
        })
      });
    } catch (error) {
      console.error('Failed to forward authorization to local monitor app', error);
    }
  },
  {
    urls: TARGET_URLS
  },
  ['requestHeaders', 'extraHeaders']
);
