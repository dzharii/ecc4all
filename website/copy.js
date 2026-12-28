// Keep each prompt selectable even when clipboard access is unavailable.
for (const prompt of document.querySelectorAll('.prompt')) {
  const text = prompt.querySelector('p');
  const button = document.createElement('button');
  button.type = 'button';
  button.textContent = 'Copy prompt';
  const status = document.createElement('span');
  status.setAttribute('role', 'status');
  prompt.append(button, status);

  let timer;
  button.addEventListener('click', async () => {
    clearTimeout(timer);
    try {
      await navigator.clipboard.writeText(text.textContent);
      status.textContent = 'Copied';
    } catch {
      const range = document.createRange();
      range.selectNodeContents(text);
      const selection = window.getSelection();
      selection.removeAllRanges();
      selection.addRange(range);
      status.textContent = 'Use your device’s Copy command.';
    }
    timer = setTimeout(() => { status.textContent = ''; }, 4000);
  });
}
