document.querySelectorAll('.ai-install, [data-copy-command]').forEach((section) => {
  const button = section.querySelector('button');
  const source = section.querySelector('.source-command');
  const code = source.querySelector('code');
  const status = section.querySelector('[role="status"]');
  const isCommand = section.hasAttribute('data-copy-command');

  button.hidden = false;
  button.addEventListener('click', async () => {
    status.textContent = '';
    try {
      await navigator.clipboard.writeText(code.textContent);
      status.textContent = isCommand
        ? 'Command copied. Paste it into Terminal.'
        : 'Prompt copied. Paste it into your coding agent.';
    } catch {
      source.focus();
      const range = document.createRange();
      range.selectNodeContents(code);
      const selection = window.getSelection();
      selection.removeAllRanges();
      selection.addRange(range);
      status.textContent = 'Text selected. Use your device’s Copy command.';
    }
  });
});
