import type {
  ChannelTemplate,
  ChannelTemplateId,
  ChatAccount,
  GVMultiChatAPI,
  QuickReplyDraftPrompt,
  RendererSnapshot,
  StatusBannerPayload
} from '../shared/types';

declare global {
  interface Window {
    gvmc: GVMultiChatAPI;
  }
}

interface EditorState {
  mode: 'add' | 'edit';
  editingAccountId: string | null;
  templateId: ChannelTemplateId;
  name: string;
  urlString: string;
  colorHex: string;
  isMuted: boolean;
  allowBackgroundAudio: boolean;
  adBlockEnabled: boolean;
  keepAliveInBackground: boolean;
  didCustomizeBackgroundAudio: boolean;
  didCustomizeAdBlock: boolean;
  searchQuery: string;
}

function isMusicDefaultBgTemplate(id: ChannelTemplateId): boolean {
  return id === 'youtubeMusic' || id === 'soundcloud';
}

function allowsBackgroundAudioInUI(account: ChatAccount): boolean {
  if (account.allowBackgroundAudio || account.template === 'soundcloud') {
    return true;
  }
  try {
    const host = new URL(account.urlString).hostname.toLowerCase();
    return host === 'soundcloud.com' || host.endsWith('.soundcloud.com');
  } catch {
    return false;
  }
}

function isYouTubeAdBlockTemplate(id: ChannelTemplateId): boolean {
  return id === 'youtube' || id === 'youtubeMusic';
}

let snapshot: RendererSnapshot | null = null;
let editorState: EditorState | null = null;
let accountPendingDeletion: ChatAccount | null = null;
let draggedAccountId: string | null = null;
let statusDismissTimer: number | null = null;
let activeDraftPrompt: QuickReplyDraftPrompt | null = null;
const customFaviconCache = new Map<string, string | null>();
let faviconDebounceTimer: number | null = null;

function el<T extends HTMLElement>(id: string): T {
  const node = document.getElementById(id);
  if (!node) {
    throw new Error(`Missing required DOM element #${id}`);
  }
  return node as T;
}

function formatBadge(count: number): string {
  return count > 99 ? '99+' : String(Math.max(0, count));
}

function extractOriginKey(rawUrl: string): string | null {
  try {
    const parsed = new URL(rawUrl);
    if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
      return null;
    }
    return parsed.origin;
  } catch {
    return null;
  }
}

function extractMonogram(template: ChannelTemplate, rawUrl: string): string {
  if (template.id === 'custom') {
    try {
      const host = new URL(rawUrl).hostname.replace(/^www\./i, '');
      if (host.length > 0) {
        return host[0].toUpperCase();
      }
    } catch {
      // Fallback to WB
    }
  }
  return template.shortBadgeText;
}

function getTemplate(id: ChannelTemplateId): ChannelTemplate {
  const templates = snapshot?.templates ?? [];
  return templates.find((t) => t.id === id) ?? templates[templates.length - 1];
}

function buildLogoNode(template: ChannelTemplate, rawUrl: string, colorHex: string): HTMLElement {
  const wrapper = document.createElement('div');
  wrapper.className = 'channel-logo';

  const bundledIconUrl = snapshot?.iconUrls[template.id];
  if (bundledIconUrl) {
    const img = document.createElement('img');
    img.src = bundledIconUrl;
    img.alt = template.displayName;
    wrapper.appendChild(img);
    return wrapper;
  }

  const origin = extractOriginKey(rawUrl);
  const cachedFavicon = origin ? customFaviconCache.get(origin) : undefined;
  if (cachedFavicon) {
    const img = document.createElement('img');
    img.src = cachedFavicon;
    img.alt = template.displayName;
    wrapper.appendChild(img);
    return wrapper;
  }

  if (template.id === 'custom' && origin && !customFaviconCache.has(origin)) {
    customFaviconCache.set(origin, null);
    void window.gvmc.fetchFaviconDataUrl(rawUrl).then((dataUrl) => {
      customFaviconCache.set(origin, dataUrl);
      if (dataUrl) {
        renderAll();
      }
    });
  }

  const monogram = document.createElement('div');
  monogram.className = 'channel-monogram';
  monogram.style.background = colorHex || template.defaultColorHex;
  monogram.textContent = extractMonogram(template, rawUrl);
  wrapper.appendChild(monogram);
  return wrapper;
}

function renderSidebar(): void {
  const currentSnapshot = snapshot;
  if (!currentSnapshot) {
    return;
  }
  const sidebarEl = el<HTMLElement>('sidebar');
  sidebarEl.classList.toggle('compact', currentSnapshot.sidebarCompact);

  const toggleBtn = el<HTMLButtonElement>('toggle-sidebar-btn');
  toggleBtn.title = currentSnapshot.sidebarCompact
    ? 'Expand Sidebar (Ctrl+\\)'
    : 'Compact Icon-Only Rail (Ctrl+\\)';

  const listEl = el<HTMLElement>('account-list');
  listEl.innerHTML = '';

  const loadedSet = new Set(currentSnapshot.loadedAccountIds ?? []);

  currentSnapshot.accounts.forEach((account, index) => {
    const template = getTemplate(account.template);
    const unread = currentSnapshot.unreadCounts[account.id] ?? 0;
    const isSelected = currentSnapshot.selectedAccountId === account.id;
    const isSleeping = !loadedSet.has(account.id);

    const row = document.createElement('button');
    row.type = 'button';
    row.className = `account-row${isSelected ? ' selected' : ''}${isSleeping ? ' sleeping' : ''}`;
    row.draggable = true;
    row.setAttribute('role', 'option');
    row.setAttribute('aria-selected', isSelected ? 'true' : 'false');
    const shortcutText = index < 9 ? ` (Ctrl+${index + 1})` : '';
    const unreadTooltip = unread > 0 ? ` • ${unread} unread` : '';
    const allowsBgAudio = allowsBackgroundAudioInUI(account);
    const bgAudioTooltip = allowsBgAudio ? ' • [Background Audio]' : '';
    const adBlockTooltip = isYouTubeAdBlockTemplate(account.template) && account.adBlockEnabled ? ' • [Ad-Free]' : '';
    const sleepTooltip = isSleeping ? ' • [Sleeping]' : '';
    row.title = `${account.name} — ${template.displayName}${shortcutText}${unreadTooltip}${bgAudioTooltip}${adBlockTooltip}${sleepTooltip}`;

    const logo = buildLogoNode(template, account.urlString, account.colorHex);
    row.appendChild(logo);

    if (unread > 0) {
      const compactBadge = document.createElement('span');
      compactBadge.className = `compact-unread-badge${account.isMuted ? ' muted' : ''}`;
      compactBadge.textContent = formatBadge(unread);
      row.appendChild(compactBadge);
    }

    if (isSleeping) {
      const compactSleep = document.createElement('span');
      compactSleep.className = 'compact-sleep-badge';
      compactSleep.textContent = 'zZ';
      compactSleep.title = 'Sleeping to save RAM';
      row.appendChild(compactSleep);
    }

    const meta = document.createElement('div');
    meta.className = 'account-meta';

    const nameLine = document.createElement('div');
    nameLine.className = 'account-name-line';
    const nameSpan = document.createElement('span');
    nameSpan.className = 'account-name';
    nameSpan.textContent = account.name;
    nameLine.appendChild(nameSpan);

    if (isSleeping) {
      const sleepGlyph = document.createElement('span');
      sleepGlyph.className = 'sleep-glyph';
      sleepGlyph.textContent = 'zZ';
      sleepGlyph.title = 'Tab is sleeping to save RAM — click to wake';
      nameLine.appendChild(sleepGlyph);
    }

    if (account.isMuted) {
      const muted = document.createElement('span');
      muted.className = 'muted-glyph';
      muted.textContent = '🔕';
      muted.title = 'Notifications muted';
      nameLine.appendChild(muted);
    }

    if (allowsBgAudio) {
      const bgAudio = document.createElement('span');
      bgAudio.className = 'bg-audio-glyph';
      bgAudio.textContent = '♫';
      bgAudio.title = 'Background audio allowed when switching tabs';
      nameLine.appendChild(bgAudio);
    }

    const channelLabel = document.createElement('div');
    channelLabel.className = 'account-channel-label';
    channelLabel.textContent = template.displayName;

    meta.appendChild(nameLine);
    meta.appendChild(channelLabel);
    row.appendChild(meta);

    const trailing = document.createElement('div');
    trailing.className = 'account-trailing';
    if (unread > 0) {
      const pill = document.createElement('span');
      pill.className = `unread-pill${account.isMuted ? ' muted' : ''}`;
      pill.textContent = formatBadge(unread);
      trailing.appendChild(pill);
    } else if (index < 9) {
      const hint = document.createElement('span');
      hint.className = 'shortcut-hint';
      hint.textContent = `^${index + 1}`;
      trailing.appendChild(hint);
    }
    row.appendChild(trailing);

    row.addEventListener('click', () => {
      void window.gvmc.selectAccount(account.id);
    });

    row.addEventListener('contextmenu', (e) => {
      e.preventDefault();
      void window.gvmc.showAccountContextMenu(account.id);
    });

    row.addEventListener('dragstart', () => {
      draggedAccountId = account.id;
    });

    row.addEventListener('dragover', (e) => {
      e.preventDefault();
      if (draggedAccountId && draggedAccountId !== account.id) {
        row.classList.add('drag-over');
      }
    });

    row.addEventListener('dragleave', () => {
      row.classList.remove('drag-over');
    });

    row.addEventListener('drop', (e) => {
      e.preventDefault();
      row.classList.remove('drag-over');
      if (draggedAccountId && draggedAccountId !== account.id) {
        void window.gvmc.reorderAccount(draggedAccountId, account.id);
      }
      draggedAccountId = null;
    });

    row.addEventListener('dragend', () => {
      draggedAccountId = null;
      row.classList.remove('drag-over');
    });

    listEl.appendChild(row);
  });

  const totalBadge = el<HTMLElement>('total-unread-badge');
  if (currentSnapshot.totalUnread > 0) {
    totalBadge.textContent = formatBadge(currentSnapshot.totalUnread);
    totalBadge.title = `Total unread messages: ${currentSnapshot.totalUnread}`;
    totalBadge.classList.remove('hidden');
  } else {
    totalBadge.classList.add('hidden');
  }
}

function renderToolbarAndOverlays(): void {
  if (!snapshot) {
    return;
  }

  const selected = snapshot.accounts.find((a) => a.id === snapshot?.selectedAccountId) ?? null;
  const navState = selected ? snapshot.navigationStates[selected.id] : undefined;

  const backBtn = el<HTMLButtonElement>('btn-back');
  const forwardBtn = el<HTMLButtonElement>('btn-forward');
  const reloadBtn = el<HTMLButtonElement>('btn-reload');
  const adBlockBtn = el<HTMLButtonElement>('btn-adblock');
  const sleepIdleBtn = el<HTMLButtonElement>('btn-sleep-idle');
  const autoSleepBtn = el<HTMLButtonElement>('btn-auto-sleep');
  const autoSleepLabel = el<HTMLElement>('auto-sleep-label');
  const autoPauseBtn = el<HTMLButtonElement>('btn-auto-pause');
  const muteBtn = el<HTMLButtonElement>('btn-mute');
  const editBtn = el<HTMLButtonElement>('btn-edit');
  const browserBtn = el<HTMLButtonElement>('btn-open-browser');

  if (selected && isYouTubeAdBlockTemplate(selected.template)) {
    adBlockBtn.classList.remove('hidden');
    adBlockBtn.classList.toggle('active', selected.adBlockEnabled);
    adBlockBtn.setAttribute('aria-pressed', selected.adBlockEnabled ? 'true' : 'false');
    adBlockBtn.title = selected.adBlockEnabled
      ? `YouTube Ad-Block: ON — Click to disable for ${selected.name}`
      : `YouTube Ad-Block: OFF — Click to enable for ${selected.name}`;
  } else {
    adBlockBtn.classList.add('hidden');
  }

  const loadedCount = snapshot.loadedAccountIds?.length ?? 0;
  const sleepingCount = Math.max(0, snapshot.accounts.length - loadedCount);
  sleepIdleBtn.disabled = snapshot.accounts.length === 0;
  sleepIdleBtn.title = `Sleep All Idle Tabs (Ctrl+Shift+Z) · Awake: ${loadedCount}, Sleeping: ${sleepingCount}`;

  autoSleepBtn.classList.toggle('active', snapshot.idleAutoSleepEnabled);
  autoSleepBtn.setAttribute('aria-pressed', snapshot.idleAutoSleepEnabled ? 'true' : 'false');
  autoSleepLabel.textContent = snapshot.idleAutoSleepEnabled
    ? `${snapshot.idleSleepTimeoutMinutes}m`
    : 'Off';
  autoSleepBtn.title = snapshot.idleAutoSleepEnabled
    ? `Idle Auto-Sleep: ON (${snapshot.idleSleepTimeoutMinutes}m) — Click to disable (change timeout in Channels menu)`
    : 'Idle Auto-Sleep: OFF — Click to enable automatic tab sleep';

  autoPauseBtn.classList.toggle('active', snapshot.autoPauseInactiveMedia);
  autoPauseBtn.setAttribute('aria-pressed', snapshot.autoPauseInactiveMedia ? 'true' : 'false');
  autoPauseBtn.title = snapshot.autoPauseInactiveMedia
    ? 'Auto-Pause Inactive Media: ON (Ctrl+Shift+P) — Click to allow background playback'
    : 'Auto-Pause Inactive Media: OFF (Ctrl+Shift+P) — Click to auto-pause audio/video when switching tabs';

  backBtn.disabled = !navState?.canGoBack;
  forwardBtn.disabled = !navState?.canGoForward;
  reloadBtn.disabled = !selected;
  muteBtn.disabled = !selected;
  editBtn.disabled = !selected;
  browserBtn.disabled = !selected;

  const logoContainer = el<HTMLElement>('toolbar-channel-logo');
  logoContainer.innerHTML = '';

  const titleEl = el<HTMLElement>('toolbar-title');
  const subtitleEl = el<HTMLElement>('toolbar-subtitle');

  if (selected) {
    const template = getTemplate(selected.template);
    logoContainer.appendChild(buildLogoNode(template, selected.urlString, selected.colorHex));
    titleEl.textContent = selected.name;
    let hostLabel = template.displayName;
    const rawHostUrl = navState?.currentUrl || selected.urlString;
    try {
      hostLabel = new URL(rawHostUrl).hostname;
    } catch {
      // Fallback to template name
    }
    subtitleEl.textContent = `${template.displayName} · ${hostLabel}`;
    muteBtn.classList.toggle('active', selected.isMuted);
    muteBtn.title = selected.isMuted ? 'Unmute Notifications' : 'Mute Notifications';
  } else {
    titleEl.textContent = 'GV MultiChat';
    subtitleEl.textContent = 'No account selected';
    muteBtn.classList.remove('active');
  }

  const progressEl = el<HTMLElement>('toolbar-progress');
  progressEl.classList.toggle('hidden', !navState?.isLoading);

  const emptyState = el<HTMLElement>('empty-state');
  const errorState = el<HTMLElement>('error-state');
  const sleepingState = el<HTMLElement>('sleeping-state');

  const isSelectedManuallySlept = Boolean(
    selected &&
      (snapshot.manuallySleptAccountIds ?? []).includes(selected.id) &&
      !(snapshot.loadedAccountIds ?? []).includes(selected.id)
  );

  if (!selected) {
    emptyState.classList.remove('hidden');
    errorState.classList.add('hidden');
    sleepingState.classList.add('hidden');
  } else if (isSelectedManuallySlept) {
    emptyState.classList.add('hidden');
    errorState.classList.add('hidden');
    sleepingState.classList.remove('hidden');
    el<HTMLElement>('sleeping-title').textContent = `${selected.name} is Sleeping`;
    const restoreUrl = snapshot.lastKnownUrls?.[selected.id] || selected.urlString;
    let restoreHost = '';
    try {
      restoreHost = new URL(restoreUrl).hostname;
    } catch {
      restoreHost = '';
    }
    el<HTMLElement>('sleeping-host').textContent = restoreHost;
  } else if (navState?.lastError && !navState.isLoading) {
    emptyState.classList.add('hidden');
    errorState.classList.remove('hidden');
    sleepingState.classList.add('hidden');
    el<HTMLElement>('error-title').textContent = `Unable to Load ${selected.name}`;
    el<HTMLElement>('error-description').textContent = navState.lastError;
  } else {
    emptyState.classList.add('hidden');
    errorState.classList.add('hidden');
    sleepingState.classList.add('hidden');
  }

  renderQuickReplyBar();
}

function renderQuickReplyBar(): void {
  const bar = el<HTMLElement>('quick-reply-bar');
  const contextEl = el<HTMLElement>('quick-reply-context');
  const input = el<HTMLInputElement>('quick-reply-input');

  if (activeDraftPrompt) {
    bar.classList.remove('hidden');
    bar.classList.add('warning');
    contextEl.textContent = `Held for ${activeDraftPrompt.senderTitle}: ${activeDraftPrompt.reason}`;
    input.value = activeDraftPrompt.draftText;
    return;
  }

  const pending = snapshot?.pendingQuickReply;
  if (pending) {
    bar.classList.remove('hidden', 'warning');
    contextEl.textContent = `Quick reply to ${pending.senderTitle} (${pending.accountName})`;
    return;
  }

  bar.classList.add('hidden');
}

function renderEditorModal(): void {
  const backdrop = el<HTMLElement>('editor-backdrop');
  if (!editorState || !snapshot) {
    backdrop.classList.add('hidden');
    return;
  }
  backdrop.classList.remove('hidden');

  const template = getTemplate(editorState.templateId);
  el<HTMLElement>('editor-modal-title').textContent =
    editorState.mode === 'add' ? 'Add Chat Account' : 'Edit Account';
  el<HTMLButtonElement>('editor-submit-btn').textContent =
    editorState.mode === 'add' ? 'Add Account' : 'Save Changes';

  const previewLogo = el<HTMLElement>('editor-preview-logo');
  previewLogo.innerHTML = '';
  previewLogo.appendChild(buildLogoNode(template, editorState.urlString, editorState.colorHex));

  renderChannelCatalog();

  const colorRow = el<HTMLElement>('color-picker-row');
  if (editorState.templateId === 'custom') {
    colorRow.classList.remove('hidden');
    const presetsEl = el<HTMLElement>('color-presets');
    presetsEl.innerHTML = '';
    for (const preset of snapshot.colorPresets) {
      const swatch = document.createElement('button');
      swatch.type = 'button';
      swatch.className = `color-swatch${
        editorState.colorHex.toUpperCase() === preset.hex.toUpperCase() ? ' selected' : ''
      }`;
      swatch.style.background = preset.hex;
      swatch.title = preset.name;
      swatch.addEventListener('click', () => {
        if (!editorState) return;
        editorState.colorHex = preset.hex;
        renderEditorModal();
      });
      presetsEl.appendChild(swatch);
    }
  } else {
    colorRow.classList.add('hidden');
  }

  const adBlockRow = el<HTMLElement>('account-adblock-row');
  if (isYouTubeAdBlockTemplate(editorState.templateId)) {
    adBlockRow.classList.remove('hidden');
    el<HTMLInputElement>('account-adblock').checked = editorState.adBlockEnabled;
  } else {
    adBlockRow.classList.add('hidden');
  }
}

function renderChannelCatalog(): void {
  if (!snapshot || !editorState) {
    return;
  }
  const catalogEl = el<HTMLElement>('channel-catalog');
  catalogEl.innerHTML = '';

  const query = editorState.searchQuery.trim().toLowerCase();
  let totalMatched = 0;

  for (const category of snapshot.categories) {
    const items = snapshot.templates.filter((t) => {
      if (t.category !== category.id) return false;
      if (!query) return true;
      return (
        t.displayName.toLowerCase().includes(query) ||
        t.defaultUrl.toLowerCase().includes(query) ||
        t.id.toLowerCase().includes(query)
      );
    });
    if (items.length === 0) {
      continue;
    }
    totalMatched += items.length;

    const group = document.createElement('div');
    const title = document.createElement('div');
    title.className = 'catalog-group-title';
    title.textContent = category.displayName;
    group.appendChild(title);

    const grid = document.createElement('div');
    grid.className = 'catalog-grid';

    for (const item of items) {
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = `catalog-item${editorState.templateId === item.id ? ' selected' : ''}`;
      btn.appendChild(buildLogoNode(item, item.defaultUrl, item.defaultColorHex));

      const label = document.createElement('span');
      label.className = 'catalog-item-name';
      label.textContent = item.displayName;
      btn.appendChild(label);

      btn.addEventListener('click', () => {
        selectTemplateInEditor(item);
      });
      grid.appendChild(btn);
    }

    group.appendChild(grid);
    catalogEl.appendChild(group);
  }

  if (totalMatched === 0) {
    const empty = document.createElement('div');
    empty.className = 'catalog-empty';
    const heading = document.createElement('strong');
    heading.textContent = 'No Matching Channels';
    const hint = document.createElement('span');
    hint.textContent = 'Try a different name or select Custom Website.';
    empty.appendChild(heading);
    empty.appendChild(hint);
    catalogEl.appendChild(empty);
  }
}

function selectTemplateInEditor(nextTemplate: ChannelTemplate): void {
  if (!editorState) {
    return;
  }
  const prevTemplate = getTemplate(editorState.templateId);
  editorState.templateId = nextTemplate.id;

  const trimmedName = editorState.name.trim();
  if (!trimmedName || trimmedName === prevTemplate.displayName) {
    editorState.name = nextTemplate.id === 'custom' ? '' : nextTemplate.displayName;
    el<HTMLInputElement>('account-name').value = editorState.name;
  }

  const trimmedUrl = editorState.urlString.trim();
  if (!trimmedUrl || trimmedUrl === 'https://' || trimmedUrl === prevTemplate.defaultUrl) {
    editorState.urlString = nextTemplate.id === 'custom' ? 'https://' : nextTemplate.defaultUrl;
    el<HTMLInputElement>('account-url').value = editorState.urlString;
  }

  if (editorState.colorHex.toUpperCase() === prevTemplate.defaultColorHex.toUpperCase()) {
    editorState.colorHex = nextTemplate.defaultColorHex;
  }

  if (!editorState.didCustomizeBackgroundAudio) {
    if (editorState.mode === 'add') {
      editorState.allowBackgroundAudio = isMusicDefaultBgTemplate(nextTemplate.id);
    } else if (!isMusicDefaultBgTemplate(prevTemplate.id) && isMusicDefaultBgTemplate(nextTemplate.id)) {
      editorState.allowBackgroundAudio = true;
    }
    el<HTMLInputElement>('account-allow-bg-audio').checked = editorState.allowBackgroundAudio;
  }

  if (!editorState.didCustomizeAdBlock) {
    if (editorState.mode === 'add') {
      editorState.adBlockEnabled = isYouTubeAdBlockTemplate(nextTemplate.id);
    } else if (!isYouTubeAdBlockTemplate(prevTemplate.id) && isYouTubeAdBlockTemplate(nextTemplate.id)) {
      editorState.adBlockEnabled = true;
    }
    el<HTMLInputElement>('account-adblock').checked = editorState.adBlockEnabled;
  }

  const prevDefaultKeepAlive = prevTemplate.category === 'messagingAndWork';
  const nextDefaultKeepAlive = nextTemplate.category === 'messagingAndWork';
  if (editorState.keepAliveInBackground === prevDefaultKeepAlive) {
    editorState.keepAliveInBackground = !editorState.isMuted && nextDefaultKeepAlive;
    el<HTMLInputElement>('account-keep-alive').checked = editorState.keepAliveInBackground;
  }

  el<HTMLElement>('editor-error').classList.add('hidden');
  renderEditorModal();
}

function syncModalHostVisibility(): void {
  const anyModalOpen = Boolean(editorState || accountPendingDeletion);
  void window.gvmc.setModalOpen(anyModalOpen);
}

function openAddModal(): void {
  const initial = getTemplate('zalo');
  editorState = {
    mode: 'add',
    editingAccountId: null,
    templateId: initial.id,
    name: initial.displayName,
    urlString: initial.defaultUrl,
    colorHex: initial.defaultColorHex,
    isMuted: false,
    allowBackgroundAudio: isMusicDefaultBgTemplate(initial.id),
    adBlockEnabled: isYouTubeAdBlockTemplate(initial.id),
    keepAliveInBackground: initial.category === 'messagingAndWork',
    didCustomizeBackgroundAudio: false,
    didCustomizeAdBlock: false,
    searchQuery: ''
  };
  populateEditorInputs();
  renderEditorModal();
  syncModalHostVisibility();
  el<HTMLInputElement>('channel-search').focus();
}

function openEditModal(account: ChatAccount): void {
  editorState = {
    mode: 'edit',
    editingAccountId: account.id,
    templateId: account.template,
    name: account.name,
    urlString: account.urlString,
    colorHex: account.colorHex,
    isMuted: account.isMuted,
    allowBackgroundAudio: Boolean(account.allowBackgroundAudio),
    adBlockEnabled: Boolean(account.adBlockEnabled),
    keepAliveInBackground: Boolean(account.keepAliveInBackground),
    didCustomizeBackgroundAudio: false,
    didCustomizeAdBlock: false,
    searchQuery: ''
  };
  populateEditorInputs();
  renderEditorModal();
  syncModalHostVisibility();
  el<HTMLInputElement>('account-name').focus();
}

function populateEditorInputs(): void {
  if (!editorState) return;
  el<HTMLInputElement>('channel-search').value = editorState.searchQuery;
  el<HTMLInputElement>('account-name').value = editorState.name;
  el<HTMLInputElement>('account-url').value = editorState.urlString;
  el<HTMLInputElement>('account-muted').checked = editorState.isMuted;
  el<HTMLInputElement>('account-allow-bg-audio').checked = editorState.allowBackgroundAudio;
  el<HTMLInputElement>('account-adblock').checked = editorState.adBlockEnabled;
  el<HTMLInputElement>('account-keep-alive').checked = editorState.keepAliveInBackground;
  el<HTMLElement>('editor-error').classList.add('hidden');
}

function closeEditorModal(): void {
  editorState = null;
  renderEditorModal();
  syncModalHostVisibility();
}

function openDeleteModal(account: ChatAccount): void {
  accountPendingDeletion = account;
  el<HTMLElement>('delete-modal-body').textContent =
    `This removes "${account.name}" from the sidebar and clears its isolated session cookies and storage.`;
  el<HTMLElement>('delete-backdrop').classList.remove('hidden');
  syncModalHostVisibility();
}

function closeDeleteModal(): void {
  accountPendingDeletion = null;
  el<HTMLElement>('delete-backdrop').classList.add('hidden');
  syncModalHostVisibility();
}

function showStatusBanner(banner: StatusBannerPayload): void {
  const pill = el<HTMLElement>('status-pill');
  pill.textContent = banner.message;
  pill.classList.toggle('error', banner.isError);
  pill.classList.remove('hidden');

  if (statusDismissTimer !== null) {
    window.clearTimeout(statusDismissTimer);
  }
  statusDismissTimer = window.setTimeout(() => {
    pill.classList.add('hidden');
    statusDismissTimer = null;
  }, 4500);
}

function renderAll(): void {
  renderSidebar();
  renderToolbarAndOverlays();
  if (editorState) {
    renderEditorModal();
  }
}

function wireEvents(): void {
  el<HTMLButtonElement>('toggle-sidebar-btn').addEventListener('click', () => {
    void window.gvmc.toggleSidebar();
  });

  el<HTMLButtonElement>('sidebar-add-btn').addEventListener('click', openAddModal);
  el<HTMLButtonElement>('btn-add-top').addEventListener('click', openAddModal);
  el<HTMLButtonElement>('empty-add-btn').addEventListener('click', openAddModal);

  el<HTMLButtonElement>('btn-back').addEventListener('click', () => {
    void window.gvmc.goBack();
  });
  el<HTMLButtonElement>('btn-forward').addEventListener('click', () => {
    void window.gvmc.goForward();
  });
  el<HTMLButtonElement>('btn-reload').addEventListener('click', (e) => {
    if (snapshot?.selectedAccountId) {
      void window.gvmc.reloadAccount(snapshot.selectedAccountId, e.shiftKey);
    }
  });
  el<HTMLButtonElement>('error-retry-btn').addEventListener('click', () => {
    if (snapshot?.selectedAccountId) {
      void window.gvmc.reloadAccount(snapshot.selectedAccountId, true);
    }
  });
  el<HTMLButtonElement>('btn-adblock').addEventListener('click', () => {
    if (snapshot?.selectedAccountId) {
      void window.gvmc.toggleYouTubeAdBlock(snapshot.selectedAccountId);
    }
  });
  el<HTMLButtonElement>('sleeping-wake-btn').addEventListener('click', () => {
    if (snapshot?.selectedAccountId) {
      void window.gvmc.wakeAccount(snapshot.selectedAccountId);
    }
  });
  el<HTMLButtonElement>('btn-sleep-idle').addEventListener('click', () => {
    void window.gvmc.sleepAllIdleTabs();
  });
  el<HTMLButtonElement>('btn-auto-sleep').addEventListener('click', () => {
    if (snapshot) {
      void window.gvmc.setIdleAutoSleepEnabled(!snapshot.idleAutoSleepEnabled);
    }
  });
  el<HTMLButtonElement>('btn-auto-pause').addEventListener('click', () => {
    void window.gvmc.toggleAutoPauseInactiveMedia();
  });
  el<HTMLButtonElement>('btn-mute').addEventListener('click', () => {
    if (snapshot?.selectedAccountId) {
      void window.gvmc.toggleMute(snapshot.selectedAccountId);
    }
  });
  el<HTMLButtonElement>('btn-edit').addEventListener('click', () => {
    const selected = snapshot?.accounts.find((a) => a.id === snapshot?.selectedAccountId);
    if (selected) {
      openEditModal(selected);
    }
  });
  el<HTMLButtonElement>('btn-open-browser').addEventListener('click', () => {
    void window.gvmc.openInBrowser();
  });

  el<HTMLInputElement>('channel-search').addEventListener('input', (e) => {
    if (!editorState) return;
    editorState.searchQuery = (e.target as HTMLInputElement).value;
    renderChannelCatalog();
  });

  el<HTMLInputElement>('account-name').addEventListener('input', (e) => {
    if (!editorState) return;
    editorState.name = (e.target as HTMLInputElement).value;
  });

  el<HTMLInputElement>('account-url').addEventListener('input', (e) => {
    if (!editorState) return;
    editorState.urlString = (e.target as HTMLInputElement).value;
    el<HTMLElement>('editor-error').classList.add('hidden');
    if (faviconDebounceTimer !== null) {
      window.clearTimeout(faviconDebounceTimer);
    }
    faviconDebounceTimer = window.setTimeout(() => {
      if (editorState?.templateId === 'custom') {
        renderEditorModal();
      }
    }, 350);
  });

  el<HTMLInputElement>('account-muted').addEventListener('change', (e) => {
    if (!editorState) return;
    editorState.isMuted = (e.target as HTMLInputElement).checked;
  });

  el<HTMLInputElement>('account-allow-bg-audio').addEventListener('change', (e) => {
    if (!editorState) return;
    editorState.allowBackgroundAudio = (e.target as HTMLInputElement).checked;
    editorState.didCustomizeBackgroundAudio = true;
  });

  el<HTMLInputElement>('account-adblock').addEventListener('change', (e) => {
    if (!editorState) return;
    editorState.adBlockEnabled = (e.target as HTMLInputElement).checked;
    editorState.didCustomizeAdBlock = true;
  });

  el<HTMLInputElement>('account-keep-alive').addEventListener('change', (e) => {
    if (!editorState) return;
    editorState.keepAliveInBackground = (e.target as HTMLInputElement).checked;
  });

  el<HTMLButtonElement>('editor-cancel-btn').addEventListener('click', closeEditorModal);
  el<HTMLElement>('editor-backdrop').addEventListener('click', (e) => {
    if (e.target === e.currentTarget) {
      closeEditorModal();
    }
  });

  el<HTMLFormElement>('editor-form').addEventListener('submit', async (e) => {
    e.preventDefault();
    if (!editorState) return;
    const errorEl = el<HTMLElement>('editor-error');

    try {
      if (editorState.mode === 'add') {
        await window.gvmc.addAccount({
          name: editorState.name,
          template: editorState.templateId,
          urlString: editorState.urlString,
          colorHex: editorState.colorHex,
          isMuted: editorState.isMuted,
          allowBackgroundAudio: editorState.allowBackgroundAudio,
          adBlockEnabled: isYouTubeAdBlockTemplate(editorState.templateId) ? editorState.adBlockEnabled : false,
          keepAliveInBackground: editorState.keepAliveInBackground
        });
      } else if (editorState.editingAccountId) {
        await window.gvmc.updateAccount({
          id: editorState.editingAccountId,
          name: editorState.name,
          template: editorState.templateId,
          urlString: editorState.urlString,
          colorHex: editorState.colorHex,
          isMuted: editorState.isMuted,
          allowBackgroundAudio: editorState.allowBackgroundAudio,
          adBlockEnabled: isYouTubeAdBlockTemplate(editorState.templateId) ? editorState.adBlockEnabled : false,
          keepAliveInBackground: editorState.keepAliveInBackground
        });
      }
      closeEditorModal();
    } catch (err) {
      errorEl.textContent =
        err instanceof Error ? err.message.replace(/^Error invoking remote method.*?:\s*/i, '') : 'Invalid account settings.';
      errorEl.classList.remove('hidden');
    }
  });

  el<HTMLButtonElement>('delete-cancel-btn').addEventListener('click', closeDeleteModal);
  el<HTMLElement>('delete-backdrop').addEventListener('click', (e) => {
    if (e.target === e.currentTarget) {
      closeDeleteModal();
    }
  });
  el<HTMLButtonElement>('delete-confirm-btn').addEventListener('click', async () => {
    if (!accountPendingDeletion) return;
    const targetId = accountPendingDeletion.id;
    closeDeleteModal();
    await window.gvmc.removeAccount(targetId);
  });

  el<HTMLFormElement>('quick-reply-form').addEventListener('submit', async (e) => {
    e.preventDefault();
    const input = el<HTMLInputElement>('quick-reply-input');
    const text = input.value;
    const targetNotificationId =
      activeDraftPrompt?.notificationId ?? snapshot?.pendingQuickReply?.notificationId;
    if (!targetNotificationId) return;
    const res = await window.gvmc.submitQuickReply(targetNotificationId, text);
    if (res.sent) {
      activeDraftPrompt = null;
      input.value = '';
      renderQuickReplyBar();
    }
  });

  el<HTMLButtonElement>('quick-reply-dismiss').addEventListener('click', () => {
    const targetNotificationId =
      activeDraftPrompt?.notificationId ?? snapshot?.pendingQuickReply?.notificationId;
    activeDraftPrompt = null;
    el<HTMLInputElement>('quick-reply-input').value = '';
    if (targetNotificationId) {
      void window.gvmc.dismissQuickReply(targetNotificationId);
    } else {
      renderQuickReplyBar();
    }
  });

  window.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') {
      if (editorState) {
        closeEditorModal();
      } else if (accountPendingDeletion) {
        closeDeleteModal();
      }
    }
  });
}

async function bootstrap(): Promise<void> {
  wireEvents();

  window.gvmc.onStateChanged((next) => {
    snapshot = next;
    renderAll();
  });

  window.gvmc.onStatusBanner((banner) => {
    showStatusBanner(banner);
  });

  window.gvmc.onOpenAddModal(() => {
    openAddModal();
  });

  window.gvmc.onOpenEditModal((account) => {
    openEditModal(account);
  });

  window.gvmc.onConfirmRemoveAccount((account) => {
    openDeleteModal(account);
  });

  window.gvmc.onQuickReplyDraft((draft) => {
    activeDraftPrompt = draft;
    renderQuickReplyBar();
  });

  snapshot = await window.gvmc.getSnapshot();
  renderAll();
}

void bootstrap();
