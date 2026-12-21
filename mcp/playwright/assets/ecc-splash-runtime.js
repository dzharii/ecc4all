'use strict';

function isBlankBrowserLocation(url) {
  return [
    /^about:blank(?:#.*)?$/,
    /^about:(?:home|newtab)$/,
    /^chrome:\/\/new-tab-page\/?$/,
    /^chrome:\/\/newtab\/?$/,
    /^edge:\/\/newtab\/?$/,
  ].some(pattern => pattern.test(url));
}

function createEccSplashInitScript(template, metadata) {
  return `(() => {
    const isBlank = (url) =>
      /^about:blank(?:#.*)?$/.test(url) ||
      /^about:(?:home|newtab)$/.test(url) ||
      /^chrome:\\/\\/new-tab-page\\/?$/.test(url) ||
      /^chrome:\\/\\/newtab\\/?$/.test(url) ||
      /^edge:\\/\\/newtab\\/?$/.test(url);
    if (!isBlank(location.href)) return;
    const render = () => {
      window.__ECC_SPLASH__ = ${JSON.stringify(metadata)};
      document.open();
      document.write(${JSON.stringify(template)});
      document.close();
    };
    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', render, { once: true });
    } else {
      render();
    }
  })();`;
}

module.exports = {
  createEccSplashInitScript,
  isBlankBrowserLocation,
};
