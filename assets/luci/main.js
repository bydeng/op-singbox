'use strict';
'require view';
'require fs';
'require ui';
'require rpc';
'require poll';

const CTL = '/usr/libexec/singbox-ctl';
const CONF = '/etc/singbox/config.json';
const CAND = '/etc/singbox/config.json.candidate';

const callServiceList = rpc.declare({
	object: 'service',
	method: 'list',
	params: ['name'],
	expect: { '': {} }
});

const callInitAction = rpc.declare({
	object: 'rc',
	method: 'init',
	params: ['name', 'action']
});

const callLogRead = rpc.declare({
	object: 'log',
	method: 'read',
	params: ['lines', 'stream', 'oneshot'],
	expect: { log: [] }
});

function notify(text, type) {
	return ui.addTimeLimitedNotification(null, E('p', text), 8000, type);
}

function serviceState(name) {
	return L.resolveDefault(callServiceList(name), {}).then(function(res) {
		const instances = Object.values((res && res[name] && res[name].instances) || {});
		const inst = instances.find(function(i) { return i.running; });
		return { running: !!inst, pid: inst ? inst.pid : null };
	});
}

async function waitRunning(name, wanted, tries) {
	let state = await serviceState(name);
	for (let i = 0; i < (tries || 12) && state.running !== wanted; i++) {
		await new Promise(function(resolve) { setTimeout(resolve, 500); });
		state = await serviceState(name);
	}
	return state.running === wanted;
}

function escapeHTML(s) {
	return s.replace(/[&<>]/g, function(c) {
		return ({ '&': '&amp;', '<': '&lt;', '>': '&gt;' })[c];
	});
}

function highlightJSONLine(line) {
	const re = /"(?:\\.|[^"\\])*"|-?\b\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b|\b(?:true|false|null)\b|[\[\]{},:]/g;
	let out = '', pos = 0, m;
	while ((m = re.exec(line)) !== null) {
		out += escapeHTML(line.slice(pos, m.index));
		const tok = m[0];
		let cls = '';
		if (tok[0] === '"') {
			cls = /^\s*:/.test(line.slice(re.lastIndex)) ? 'sb-p' : 'sb-s';
		} else if (tok === 'true' || tok === 'false' || tok === 'null') {
			cls = 'sb-o';
		} else if (/^-?\d/.test(tok)) {
			cls = 'sb-n';
		} else if (/^[{}\[\],:]$/.test(tok)) {
			cls = 'sb-b';
		}
		out += cls ? '<span class="' + cls + '">' + escapeHTML(tok) + '</span>' : escapeHTML(tok);
		pos = re.lastIndex;
	}
	return out + escapeHTML(line.slice(pos));
}

function createEditor(text, onInput) {
	const pre = E('pre', { 'aria-hidden': 'true' });
	const textarea = E('textarea', {
		'spellcheck': 'false',
		'autocomplete': 'off',
		'autocapitalize': 'off'
	});
	const syncScroll = function() {
		pre.scrollTop = textarea.scrollTop;
		pre.scrollLeft = textarea.scrollLeft;
	};
	const paint = function() {
		pre.innerHTML = textarea.value.split('\n').map(highlightJSONLine).join('\n') + '\n';
		syncScroll();
	};
	textarea.value = text;
	new ResizeObserver(function() {
		pre.style.fontSize = getComputedStyle(textarea).fontSize;
	}).observe(textarea);
	textarea.addEventListener('input', function() { paint(); onInput(); });
	textarea.addEventListener('scroll', syncScroll);
	textarea.addEventListener('focus', function() {
		textarea.style.caretColor = getComputedStyle(pre).color;
	});
	textarea.addEventListener('keydown', function(ev) {
		if (ev.key !== 'Tab' || ev.shiftKey || ev.ctrlKey || ev.altKey || ev.metaKey)
			return;
		ev.preventDefault();
		if (!document.execCommand('insertText', false, '  ')) {
			textarea.setRangeText('  ', textarea.selectionStart, textarea.selectionEnd, 'end');
			paint();
			onInput();
		}
	});
	paint();
	return {
		node: E('div', { 'class': 'sb-editor' }, [ pre, textarea ]),
		textarea: textarea,
		setText: function(value) {
			if (textarea.value !== value) {
				textarea.value = value;
				paint();
			}
		}
	};
}

const STYLE = `
.sb-panes .right { margin: .5em 0; }
body:has(.sb-panes) .cbi-page-actions { display: none !important; }
.sb-editor { position: relative; height: 60vh; min-height: 300px; border: 1px solid rgba(128,128,128,.4); border-radius: 4px; overflow: hidden; }
.sb-editor pre, .sb-editor textarea {
 position: absolute; top: 0; left: 0; width: 100%; height: 100%; margin: 0; padding: 8px; border: 0; box-sizing: border-box;
 font: 13px/1.5 ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; tab-size: 2; overflow: auto;
 background: transparent; letter-spacing: normal; word-spacing: normal;
 white-space: pre-wrap; overflow-wrap: anywhere; word-break: normal; scrollbar-gutter: stable;
}
.sb-editor pre { pointer-events: none; overflow: hidden; color: inherit; }
.sb-editor pre * { background: none; padding: 0; margin: 0; border: 0; font: inherit; }
.sb-editor textarea { color: transparent; resize: none; outline: none; max-width: none; min-height: 0; }
.sb-s, .sb-running { color: color-mix(in srgb, #2e9e5b 60%, currentColor); }
.sb-o, .sb-stopped { color: color-mix(in srgb, #d14d4d 60%, currentColor); }
.sb-n { color: color-mix(in srgb, #c4660a 60%, currentColor); }
.sb-p { color: color-mix(in srgb, #3d7ed6 60%, currentColor); }
.sb-b { color: color-mix(in srgb, #8a8a8a 50%, currentColor); }
.sb-warn { color: color-mix(in srgb, var(--warn-color-high, var(--warning-heading-color, #c7841a)) 60%, currentColor); }
.sb-error { color: color-mix(in srgb, var(--error-color-high, var(--danger, #d14d4d)) 60%, currentColor); }
.sb-log { max-height: 50vh; min-height: 160px; overflow: auto; white-space: pre-wrap; word-break: break-all; font: 12px/1.4 ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; margin: 0; }
.sb-webui a { margin-right: .4em; }
.sb-update-result .btn { padding: 2px 8px; margin-left: .5em; }
.sb-muted { opacity: .75; }
.sb-code { font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; }
`;

function linkButton(url, label) {
	return E('a', {
		'class': 'btn cbi-button',
		'href': url,
		'target': '_blank',
		'rel': 'noopener noreferrer'
	}, label);
}

function webInterfaces(cfg) {
	const out = [];
	if (!cfg || typeof cfg !== 'object') return out;
	const host = window.location.hostname.replace(/^\[|\]$/g, '');
	function usableHost(addr) {
		addr = String(addr || '').trim();
		if (addr === '0.0.0.0' || addr === '::' || addr === '' || addr === '*') return host;
		return addr;
	}
	function fmtURL(h, port, path) {
		const hostPart = h.includes(':') ? '[' + h + ']' : h;
		return 'http://' + hostPart + ':' + port + path;
	}
	if (Array.isArray(cfg.services)) {
		for (const s of cfg.services) {
			if (s && s.type === 'api' && s.listen_port) {
				const h = usableHost(s.listen);
				const url = fmtURL(h, s.listen_port, '/dashboard/');
				out.push({ url: url, label: '打开 Dashboard', local: (h === '127.0.0.1' || h === '::1') });
			}
		}
	}
	const ca = cfg.experimental && cfg.experimental.clash_api;
	if (ca && ca.external_controller) {
		const m = /^(?:\[([^\]]+)\]|([^:]+)):(\d+)$/.exec(ca.external_controller);
		if (m) {
			const h = usableHost(m[1] || m[2]);
			const uiPath = ca.external_ui ? '/ui/' : '';
			if (uiPath) out.push({ url: fmtURL(h, Number(m[3]), uiPath), label: '打开 Clash 面板', local: (h === '127.0.0.1' || h === '::1') });
		}
	}
	return out;
}

return view.extend({
	load: async function() {
		let configText = '', version = '', boot = false, error = null;
		try {
			configText = await fs.read(CONF);
		} catch (e) {
			error = e.message || String(e);
		}
		try {
			const r = await fs.exec(CTL, [ 'version' ]);
			if (r && r.code === 0) {
				const m = /^sing-box version\s+(\S+)/m.exec(r.stdout || '');
				version = m ? m[1] : ((r.stdout || '').split('\n')[0] || '');
			}
		} catch (e) {}
		try {
			const r = await fs.exec(CTL, [ 'enabled' ]);
			boot = !!(r && r.code === 0);
		} catch (e) {}
		return { configText: configText, version: version, boot: boot, error: error };
	},

	render: function(data) {
		const self = this;
		if (!document.getElementById('sing-box-ui-style')) {
			const style = E('style', { 'id': 'sing-box-ui-style' }, STYLE);
			document.head.appendChild(style);
		}
		this.configText = data.configText || '';
		this.dirty = false;
		this.currentConfig = null;
		try { this.currentConfig = JSON.parse(this.configText); } catch (e) {}

		this.statusEl = E('span', { 'id': 'sing-box-status' }, E('em', {}, '检测中…'));
		this.toggleButton = E('button', { 'class': 'btn cbi-button', 'type': 'button' }, '检测中…');
		this.restartButton = E('button', { 'class': 'btn cbi-button cbi-button-neutral', 'type': 'button', 'style': 'display:none' }, '重启');
		this.toggleButton.disabled = true;
		this.restartButton.disabled = true;
		this.toggleButton.addEventListener('click', function() {
			const running = self.isRunningNow;
			self.handleServiceAction(running ? 'stop' : 'start');
		});
		this.restartButton.addEventListener('click', function() { self.handleServiceAction('restart'); });

		function valueRow(label, content) {
			return E('div', { 'class': 'cbi-value' }, [
				E('label', { 'class': 'cbi-value-title' }, label),
				E('div', { 'class': 'cbi-value-field' }, content)
			]);
		}

		this.versionEl = E('span', {}, data.version || '未知');
		this.updateButton = E('button', { 'class': 'btn cbi-button', 'type': 'button' }, '检查更新');
		this.updateResult = E('span', { 'class': 'sb-update-result sb-muted' }, '点击检查 GitHub 上的最新版本');
		this.updateButton.addEventListener('click', function() { self.handleUpdateCheck(); });
		this.addSubButton = E('button', { 'class': 'btn cbi-button cbi-button-action', 'type': 'button' }, '添加订阅');
		this.deleteSubButton = E('button', { 'class': 'btn cbi-button cbi-button-negative', 'type': 'button' }, '删除订阅');
		this.providersEl = E('span', {});
		this.addSubButton.addEventListener('click', function() { self.openAddSubscription(); });
		this.deleteSubButton.addEventListener('click', function() { self.openDeleteProvider(); });
		this.webUiBox = E('div', { 'class': 'sb-webui' });
		this.bootCheck = E('input', { 'type': 'checkbox' });
		this.bootCheck.checked = !!data.boot;
		this.bootCheck.addEventListener('change', function() { self.handleBootChange(); });
		this.bootLabel = E('span', {}, '开机自动启动');

		const statusPane = E('div', { 'class': 'cbi-section' }, [
			E('p', { 'class': 'cbi-section-descr' }, 'sing-box 服务状态与控制。'),
			valueRow('运行状态', this.statusEl),
			valueRow('操作', [
				this.toggleButton, ' ', this.restartButton
			]),
			valueRow('版本', this.versionEl),
			valueRow('软件更新', [ this.updateButton, ' ', this.updateResult ]),
			valueRow('二进制', E('span', { 'class': 'sb-code' }, '/usr/local/bin/sing-box')),
			valueRow('配置', E('span', { 'class': 'sb-code' }, CONF)),
			valueRow('订阅 providers', [ this.addSubButton, ' ', this.deleteSubButton, ' ', this.providersEl ]),
			valueRow('启动', E('label', {}, [ this.bootCheck, ' ', this.bootLabel ])),
			valueRow('Web 界面', this.webUiBox)
		]);
		if (data.error) {
			statusPane.appendChild(E('div', { 'class': 'alert-message warning' }, '读取配置失败：' + data.error));
		}
		self.updateWebUi(self.currentConfig);
		self.updateProvidersInfo(self.currentConfig);

		// Configuration editor.
		this.editor = createEditor(this.configText, function() {
			self.dirty = true;
			self.updateEditorButtons();
		});
		this.fileTabLink = E('a', {}, 'config.json');
		this.editorBox = E('div', {}, this.editor.node);
		this.readButton = E('button', { 'class': 'btn cbi-button', 'type': 'button' }, '重新读取');
		this.saveButton = E('button', { 'class': 'btn cbi-button cbi-button-save', 'type': 'button' }, '保存并应用');
		this.readButton.addEventListener('click', function() { self.handleRead(); });
		this.saveButton.addEventListener('click', function() { self.handleSave(); });
		this.updateEditorButtons();

		const configPane = E('div', { 'class': 'cbi-section' }, [
			E('p', { 'class': 'cbi-section-descr' },
				'直接编辑 sing-box 的 config.json。保存前会执行 sing-box check；校验通过才会替换配置并触发热加载，失败则保留原配置并显示错误。'),
			E('ul', { 'class': 'cbi-tabmenu' }, E('li', { 'class': 'cbi-tab' }, this.fileTabLink)),
			this.editorBox,
			E('div', { 'class': 'right' }, [ this.readButton, ' ', this.saveButton ])
		]);

		// Log pane.
		this.logBox = E('pre', { 'class': 'sb-log' }, '加载中…');
		this.logStatusEl = E('span', { 'class': 'sb-muted' }, '');
		const logPane = E('div', { 'data-tab': 'log', 'data-tab-title': '服务日志' }, [
			E('div', { 'class': 'cbi-section' }, [
				E('div', { 'class': 'right' }, E('button', {
					'class': 'btn cbi-button',
					'type': 'button',
					'click': function() { self.updateLog(true); }
				}, '刷新')),
				this.logStatusEl,
				this.logBox
			])
		]);

		const panes = E('div', { 'class': 'sb-panes' }, [
			E('div', { 'data-tab': 'status', 'data-tab-title': '运行状态' }, statusPane),
			E('div', { 'data-tab': 'config', 'data-tab-title': '配置' }, configPane),
			logPane
		]);

		logPane.addEventListener('cbi-tab-active', function() {
			self.updateLog(true).then(function() { self.logBox.scrollTop = self.logBox.scrollHeight; });
		});

		poll.add(function() {
			const tasks = [ self.updateStatus() ];
			if (logPane.getAttribute('data-tab-active') === 'true')
				tasks.push(self.updateLog(false));
			return Promise.all(tasks);
		}, 5);

		const page = E('div', {}, [ E('h2', { 'name': 'content' }, 'sing-box'), panes ]);
		ui.tabs.initTabGroup(panes.childNodes);
		self.updateStatus();
		return page;
	},

	updateWebUi: function(cfg) {
		const nodes = [];
		for (const item of webInterfaces(cfg)) {
			if (item.local) {
				nodes.push(E('div', { 'class': 'cbi-value-description' },
					'面板监听在回环地址 ' + item.url + '，请通过 SSH 隧道访问。'));
			} else {
				nodes.push(linkButton(item.url, item.label));
			}
		}
		if (!nodes.length)
			nodes.push(E('span', { 'class': 'cbi-value-description' },
				'当前配置未启用 Dashboard / Clash API。修改配置并重新加载后此处会自动更新。'));
		this.webUiBox.replaceChildren.apply(this.webUiBox, nodes);
	},

	updateProvidersInfo: function(cfg) {
		const providers = (cfg && Array.isArray(cfg.providers)) ? cfg.providers : [];
		if (!providers.length) {
			this.providersEl.replaceChildren(E('span', { 'class': 'sb-muted' }, '未配置 providers'));
			this.deleteSubButton.disabled = true;
			return;
		}
		this.deleteSubButton.disabled = false;
		const names = providers.map(function(p) { return (p && p.tag) ? p.tag : '(未命名)'; });
		this.providersEl.replaceChildren(E('span', {}, '已配置 ' + providers.length + ' 个：' + names.join('、')));
	},

	openAddSubscription: async function() {
		if (this.dirty) {
			ui.addNotification(null, E('p', '配置编辑器中有未保存的修改，请先保存或重新读取后再添加订阅。'), 'warning');
			return;
		}
		let text, cfg;
		try {
			text = await fs.read(CONF);
			cfg = JSON.parse(text);
		} catch (e) {
			ui.addNotification(null, E('p', '读取当前配置失败：' + (e.message || e)), 'error');
			return;
		}
		this.configText = text;
		this.currentConfig = cfg;
		this.editor.setText(text);
		this.dirty = false;
		this.updateEditorButtons();
		this.updateWebUi(cfg);
		this.updateProvidersInfo(cfg);

		const providers = Array.isArray(cfg.providers) ? cfg.providers : [];
		const existingTags = new Set(providers.map(function(p) { return p && p.tag; }));
		let suggestion = 'sub', n = 2;
		while (existingTags.has(suggestion)) suggestion = 'sub' + n++;

		const tagInput = E('input', {
			'type': 'text', 'class': 'cbi-input-text', 'autocomplete': 'off',
			'spellcheck': 'false', 'style': 'width:100%', 'placeholder': '例如 sub2'
		});
		tagInput.value = suggestion;
		const urlInput = E('input', {
			'type': 'text', 'class': 'cbi-input-text', 'autocomplete': 'off',
			'spellcheck': 'false', 'style': 'width:100%',
			'placeholder': 'https://…（sing-box 格式节点列表）'
		});
		const intervalSelect = E('select', { 'class': 'cbi-input-select' }, [
			'1h', '3h', '6h', '12h', '24h'
		].map(function(v) {
			return E('option', { 'value': v, 'selected': v === '6h' ? 'selected' : null }, v);
		}));
		const addGroups = E('input', { 'type': 'checkbox' });
		addGroups.checked = true;
		const formError = E('div', { 'class': 'alert-message error', 'style': 'display:none' });
		const showError = function(msg) {
			formError.textContent = msg || '';
			formError.style.display = msg ? '' : 'none';
		};
		const self = this;
		const submitButton = E('button', {
			'class': 'btn cbi-button cbi-button-action',
			'type': 'button',
			'click': function() {
				self.applyAddSubscription({
					tag: tagInput.value, url: urlInput.value,
					interval: intervalSelect.value, addGroups: addGroups.checked
				}, showError, submitButton);
			}
		}, '添加并应用');
		const cancelButton = E('button', {
			'class': 'btn', 'type': 'button', 'click': ui.hideModal
		}, '取消');

		ui.showModal('添加订阅（providers）', [
			E('p', { 'class': 'cbi-section-descr' },
				'新增一个 reF1nd sing-box 远程订阅 provider；现有 providers 会保留。节点由 sing-box 自动拉取并按更新间隔刷新。'),
			E('div', { 'class': 'sb-sub-form' }, [
				E('div', { 'class': 'cbi-value' }, [
					E('label', { 'class': 'cbi-value-title' }, '标签 tag'),
					E('div', { 'class': 'cbi-value-field' }, tagInput)
				]),
				E('div', { 'class': 'cbi-value' }, [
					E('label', { 'class': 'cbi-value-title' }, '订阅 URL'),
					E('div', { 'class': 'cbi-value-field' }, urlInput)
				]),
				E('div', { 'class': 'cbi-value' }, [
					E('label', { 'class': 'cbi-value-title' }, '更新间隔'),
					E('div', { 'class': 'cbi-value-field' }, intervalSelect)
				]),
				E('div', { 'class': 'cbi-value' }, [
					E('label', { 'class': 'cbi-value-title' }, '选择组'),
					E('div', { 'class': 'cbi-value-field' },
						E('label', {}, [ addGroups, ' ', '将新订阅加入现有 providers 分组' ]))
				]),
				E('p', { 'class': 'cbi-value-description' },
					'标签仅可用字母、数字、点、下划线和连字符。缓存路径会自动设为 /etc/singbox/{tag}.json（{tag} 替换为所填标签）。'),
				E('p', { 'class': 'cbi-value-description' },
					'勾选“加入现有分组”会把新 provider 的标签追加到现有的 selector / urltest providers 列表，现有节点和已选节点保持不变。')
			]),
			formError,
			E('div', { 'class': 'right' }, [ cancelButton, ' ', submitButton ])
		]);
		setTimeout(function() { try { tagInput.focus(); } catch (e) {} }, 50);
	},

	applyAddSubscription: async function(input, showError, submitButton) {
		const tag = String(input.tag || '').trim();
		const url = String(input.url || '').trim();
		const interval = input.interval || '6h';
		showError('');
		if (!/^[A-Za-z0-9][A-Za-z0-9_.-]{0,31}$/.test(tag)) {
			showError('标签只能使用字母、数字、点、下划线和连字符，须以字母或数字开头，最长 32 个字符。');
			return;
		}
		if (!/^https?:\/\/\S+$/i.test(url)) {
			showError('订阅 URL 必须以 http:// 或 https:// 开头，且不能包含空白字符。');
			return;
		}
		try {
			const parsed = new URL(url);
			if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') throw new Error('bad scheme');
		} catch (e) {
			showError('订阅 URL 格式无效。');
			return;
		}
		if (!/^(1h|3h|6h|12h|24h)$/.test(interval)) {
			showError('更新间隔无效。');
			return;
		}
		submitButton.disabled = true;
		const oldText = submitButton.textContent;
		submitButton.textContent = '校验并应用中…';
		try {
			const text = await fs.read(CONF);
			const cfg = JSON.parse(text);
			const providers = Array.isArray(cfg.providers) ? cfg.providers : [];
			if (providers.some(function(p) { return p && p.tag === tag; })) {
				showError('已存在标签为 “' + tag + '” 的 provider，请换一个标签。');
				return;
			}
			if (Array.isArray(cfg.outbounds) && cfg.outbounds.some(function(o) { return o && o.tag === tag; })) {
				showError('标签 “' + tag + '” 与现有出站组重名，请换一个标签。');
				return;
			}
			const path = '/etc/singbox/' + tag + '.json';
			if (providers.some(function(p) { return p && p.path === path; })) {
				showError('缓存路径 ' + path + ' 已被其他 provider 使用，请换一个标签。');
				return;
			}
			if (!Array.isArray(cfg.providers)) cfg.providers = [];
			cfg.providers.push({
				type: 'remote',
				tag: tag,
				url: url,
				path: path,
				update_interval: interval,
				health_check: {
					enabled: true,
					url: 'https://www.gstatic.com/generate_204',
					interval: '10m',
					timeout: '3s'
				}
			});
			if (input.addGroups && Array.isArray(cfg.outbounds)) {
				const bootstrapTag = 'op-singbox-bootstrap-direct';
				let usedBootstrap = false;
				for (const out of cfg.outbounds) {
					if (!out) continue;
					if (out.tag === bootstrapTag) {
						usedBootstrap = true;
						continue;
					}
					if (Array.isArray(out.providers) && !out.providers.includes(tag))
						out.providers.push(tag);
					if (Array.isArray(out.outbounds) && out.outbounds.includes(bootstrapTag)) {
						out.outbounds = out.outbounds.filter(function(t) { return t !== bootstrapTag; });
						usedBootstrap = true;
					}
				}
				// A fresh starter config uses a temporary direct fallback so
				// sing-box can run before any subscription exists. Once the
				// first real provider is added to the groups, remove it so it
				// cannot win URLTest / auto-selection against real nodes.
				if (usedBootstrap)
					cfg.outbounds = cfg.outbounds.filter(function(out) { return !out || out.tag !== bootstrapTag; });
			}
			const newText = JSON.stringify(cfg, null, 2) + '\n';
			await fs.write(CAND, newText, 0o600);
			const result = await fs.exec(CTL, [ 'apply' ]);
			if (!result || result.code !== 0) {
				const output = [ (result && result.stderr) || '', (result && result.stdout) || '' ].join('\n').trim();
				showError('sing-box check 未通过，原配置未替换：' + (output || '未知错误'));
				return;
			}
			this.configText = newText;
			this.currentConfig = cfg;
			this.editor.setText(newText);
			this.dirty = false;
			this.updateEditorButtons();
			this.updateWebUi(cfg);
			this.updateProvidersInfo(cfg);
			ui.hideModal();
			notify('订阅 “' + tag + '” 已添加到 providers。', 'info');
			const state = await serviceState('sing-box');
			if (!state.running) {
				notify('配置已保存。sing-box 当前未运行，启动后会拉取新订阅。', 'info');
				return;
			}
			try {
				await callInitAction('sing-box', 'reload');
				notify('sing-box 已热加载；新订阅节点会在后台拉取，稍后可在面板或日志查看。', 'info');
			} catch (e) {
				ui.addNotification(null, E('p', '订阅已写入，但热加载失败：' + (e.message || e)), 'warning');
			}
		} catch (e) {
			showError('添加订阅失败：' + (e.message || e));
		} finally {
			submitButton.disabled = false;
			submitButton.textContent = oldText;
		}
	},

	openDeleteProvider: async function() {
		if (this.dirty) {
			ui.addNotification(null, E('p', '配置编辑器中有未保存的修改，请先保存或重新读取后再删除订阅。'), 'warning');
			return;
		}
		let text, cfg;
		try {
			text = await fs.read(CONF);
			cfg = JSON.parse(text);
		} catch (e) {
			ui.addNotification(null, E('p', '读取当前配置失败：' + (e.message || e)), 'error');
			return;
		}
		this.configText = text;
		this.currentConfig = cfg;
		this.editor.setText(text);
		this.dirty = false;
		this.updateEditorButtons();
		this.updateWebUi(cfg);
		this.updateProvidersInfo(cfg);

		const providers = Array.isArray(cfg.providers) ? cfg.providers : [];
		if (!providers.length) {
			ui.addNotification(null, E('p', '当前没有配置任何 provider。'), 'info');
			return;
		}
		const canDelete = providers.length > 1;
		const self = this;
		const rows = providers.map(function(p) {
			const tag = (p && p.tag) ? p.tag : '(未命名)';
			const meta = [];
			if (p && p.type) meta.push('类型 ' + p.type);
			if (p && p.update_interval) meta.push('更新间隔 ' + p.update_interval);
			if (p && p.path) meta.push('缓存 ' + p.path);
			const deleteButton = E('button', {
				'class': 'btn cbi-button cbi-button-negative',
				'type': 'button',
				'disabled': canDelete ? null : 'disabled'
			}, '删除');
			deleteButton.addEventListener('click', function() { self.handleDeleteProvider(tag); });
			return E('div', { 'class': 'cbi-value' }, [
				E('label', { 'class': 'cbi-value-title sb-code' }, tag),
				E('div', { 'class': 'cbi-value-field' }, [
					E('span', { 'class': 'sb-muted' }, meta.join(' · ')),
					' ',
					deleteButton
				])
			]);
		});
		const children = [
			E('p', { 'class': 'cbi-section-descr' }, canDelete
				? '选择要从 providers 中删除的订阅。删除会同时移除所有策略组中的该 provider 引用，并清理其缓存文件。'
				: '至少需要保留一个 provider；当前只有一个订阅，不能从 LuCI 删除。')
		];
		children.push(E('div', { 'class': 'sb-provider-list' }, rows));
		if (canDelete) {
			children.push(E('p', { 'class': 'cbi-value-description' },
				'删除会立即写入配置并热加载 sing-box，该 provider 的节点将从各策略组中消失。'));
		}
		children.push(E('div', { 'class': 'right' },
			E('button', { 'class': 'btn', 'type': 'button', 'click': ui.hideModal }, '关闭')));
		ui.showModal('删除订阅（providers）', children);
	},

	handleDeleteProvider: function(tag) {
		const self = this;
		const formError = E('div', { 'class': 'alert-message error', 'style': 'display:none' });
		const showError = function(msg) {
			formError.textContent = msg || '';
			formError.style.display = msg ? '' : 'none';
		};
		const confirmButton = E('button', {
			'class': 'btn cbi-button cbi-button-negative', 'type': 'button'
		}, '确认删除');
		confirmButton.addEventListener('click', function() {
			self.applyDeleteProvider(tag, showError, confirmButton);
		});
		ui.showModal('确认删除订阅', [
			E('p', {}, '确定要从 providers 删除订阅 “' + tag + '” 吗？'),
			E('p', { 'class': 'cbi-value-description' },
				'该订阅会从 providers 和所有策略组的 providers 列表中移除，其本地缓存文件也会被删除。操作会立即保存并热加载 sing-box。'),
			formError,
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'btn', 'type': 'button', 'click': ui.hideModal }, '取消'),
				' ',
				confirmButton
			])
		]);
	},

	applyDeleteProvider: async function(tag, showError, submitButton) {
		showError('');
		submitButton.disabled = true;
		const oldText = submitButton.textContent;
		submitButton.textContent = '校验并应用中…';
		let oldPath = null;
		try {
			const text = await fs.read(CONF);
			const before = JSON.parse(text);
			const providers = Array.isArray(before.providers) ? before.providers : [];
			const target = providers.find(function(p) { return p && p.tag === tag; });
			if (!target) throw new Error('provider “' + tag + '” 已不存在，请关闭窗口后重试。');
			if (providers.length <= 1) throw new Error('至少保留一个 provider，不能删除最后一个。');
			oldPath = (typeof target.path === 'string' && target.path) ? target.path : null;

			// Re-parse to get an independent copy; only providers membership and
			// provider tags in outbound groups are changed.
			const cfg = JSON.parse(text);
			cfg.providers = cfg.providers.filter(function(p) { return p && p.tag !== tag; });
			const blockers = [];
			for (const out of (cfg.outbounds || [])) {
				if (out && Array.isArray(out.providers) && out.providers.includes(tag)) {
					out.providers = out.providers.filter(function(t) { return t !== tag; });
					if (!out.providers.length) blockers.push(out.tag);
				}
			}
			if (blockers.length) {
				throw new Error('删除后以下策略组将没有任何 provider：' + blockers.join('、') +
					'。请先为它们加入其他 provider，或直接编辑配置。');
			}
			const newText = JSON.stringify(cfg, null, 2) + '\n';
			await fs.write(CAND, newText, 0o600);
			const result = await fs.exec(CTL, [ 'apply' ]);
			if (!result || result.code !== 0) {
				const output = [ (result && result.stderr) || '', (result && result.stdout) || '' ].join('\n').trim();
				showError('sing-box check 未通过，原配置未替换：' + (output || '未知错误'));
				return;
			}
			this.configText = newText;
			this.currentConfig = cfg;
			this.editor.setText(newText);
			this.dirty = false;
			this.updateEditorButtons();
			this.updateWebUi(cfg);
			this.updateProvidersInfo(cfg);
			ui.hideModal();
			notify('订阅 “' + tag + '” 已从 providers 移除。', 'info');

			const state = await serviceState('sing-box');
			let reloadOk = true;
			if (state.running) {
				try {
					await callInitAction('sing-box', 'reload');
					await new Promise(function(resolve) { setTimeout(resolve, 1500); });
				} catch (e) {
					reloadOk = false;
					ui.addNotification(null, E('p', '订阅已删除，但热加载失败：' + (e.message || e)), 'warning');
				}
			}
			if (oldPath && reloadOk) {
				try {
					const cleaned = await fs.exec(CTL, [ 'forget-cache', oldPath ]);
					if (!cleaned || cleaned.code !== 0)
						throw new Error(((cleaned && (cleaned.stderr || cleaned.stdout)) || '清理命令失败').trim());
				} catch (e) {
					ui.addNotification(null, E('p', '订阅已删除，但缓存文件未清理：' + (e.message || e)), 'warning');
				}
			}
			if (state.running && reloadOk)
				notify('sing-box 已热加载，该订阅的节点已从策略组移除。', 'info');
		} catch (e) {
			showError('删除订阅失败：' + (e.message || e));
		} finally {
			submitButton.disabled = false;
			submitButton.textContent = oldText;
		}
	},

	updateStatus: async function() {
		let state = { running: false, pid: null };
		try { state = await serviceState('sing-box'); } catch (e) {}
		this.isRunningNow = state.running;
		if (state.running) {
			this.statusEl.replaceChildren(E('em', { 'class': 'sb-running' },
				'运行中' + (state.pid ? '（PID ' + state.pid + '）' : '')));
		} else {
			this.statusEl.replaceChildren(E('em', { 'class': 'sb-stopped' }, '未运行'));
		}
		const toggle = this.toggleButton;
		toggle.disabled = false;
		toggle.textContent = state.running ? '停止' : '启动';
		toggle.className = 'btn cbi-button ' + (state.running ? 'cbi-button-negative' : 'cbi-button-action');
		this.restartButton.style.display = state.running ? '' : 'none';
		this.restartButton.disabled = false;
	},

	handleUpdateCheck: async function() {
		const button = this.updateButton, resultEl = this.updateResult;
		button.disabled = true;
		button.textContent = '检查中…';
		resultEl.className = 'sb-update-result sb-muted';
		resultEl.textContent = '正在查询 GitHub 最新版本…';
		try {
			const res = await fs.exec(CTL, [ 'update-check' ]);
			if (!res || res.code !== 0)
				throw new Error(((res && (res.stderr || res.stdout)) || '检查命令执行失败').trim());
			const info = {};
			for (const line of (res.stdout || '').split('\n')) {
				const i = line.indexOf('=');
				if (i > 0) info[line.slice(0, i)] = line.slice(i + 1).trim();
			}
			if (!info.latest) throw new Error('未能解析最新版本信息');
			const nodes = [];
			if (info.available === '1') {
				nodes.push(E('em', { 'class': 'sb-warn' },
					'发现新版本 ' + info.latest + '（当前 ' + info.current + '）'));
				if (info.url) nodes.push(linkButton(info.url, '查看发布'));
			} else {
				nodes.push(E('em', { 'class': 'sb-running' },
					'已是最新版本（' + info.current + '）'));
			}
			resultEl.className = 'sb-update-result';
			resultEl.replaceChildren.apply(resultEl, nodes);
			button.textContent = '重新检查';
		} catch (e) {
			resultEl.className = 'sb-update-result sb-error';
			resultEl.textContent = '检查失败：' + (e.message || e);
			button.textContent = '检查更新';
			ui.addNotification(null, E('p', '检查更新失败：' + (e.message || e)), 'error');
		} finally {
			button.disabled = false;
		}
	},

	updateEditorButtons: function() {
		this.fileTabLink.textContent = 'config.json' + (this.dirty ? ' *' : '');
		this.saveButton.disabled = !this.dirty;
	},

	handleServiceAction: function(action) {
		const self = this;
		const question = {
			stop: '停止服务会中断当前代理连接，继续吗？',
			restart: '重启服务会中断当前连接数秒，继续吗？'
		}[action];
		if (!question) {
			this.runServiceAction(action);
			return;
		}
		const title = action === 'stop' ? '停止 sing-box' : '重启 sing-box';
		ui.showModal(title, [
			E('p', {}, question),
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'btn', 'click': ui.hideModal }, '取消'),
				' ',
				E('button', {
					'class': 'btn ' + (action === 'stop' ? 'cbi-button-negative' : 'cbi-button-action'),
					'click': function() { self.runServiceAction(action); }
				}, title)
			])
		]);
	},

	runServiceAction: async function(action) {
		ui.hideModal();
		this.toggleButton.disabled = true;
		this.restartButton.disabled = true;
		try {
			await callInitAction('sing-box', action);
			const wanted = action !== 'stop';
			const ok = await waitRunning('sing-box', wanted, 20);
			if (ok) {
				notify({ start: 'sing-box 已启动', stop: 'sing-box 已停止', restart: 'sing-box 已重启' }[action] || '操作完成', 'info');
			} else {
				notify(wanted ? 'sing-box 未启动，请查看服务日志。' : 'sing-box 未停止。', 'warning');
			}
		} catch (e) {
			ui.addNotification(null, E('p', '服务操作失败：' + (e.message || e)), 'error');
		} finally {
			await this.updateStatus();
		}
	},

	handleBootChange: async function() {
		const self = this;
		const wanted = this.bootCheck.checked;
		this.bootCheck.disabled = true;
		try {
			const r = await fs.exec(CTL, [ wanted ? 'enable' : 'disable' ]);
			if (r.code !== 0)
				throw new Error((r.stderr || r.stdout || '命令失败').trim());
			notify(wanted ? '已设置开机自动启动 sing-box。' : '已取消 sing-box 开机自动启动。', 'info');
		} catch (e) {
			this.bootCheck.checked = !wanted;
			ui.addNotification(null, E('p', '设置开机启动失败：' + (e.message || e)), 'error');
		} finally {
			this.bootCheck.disabled = false;
		}
	},

	handleRead: async function() {
		if (this.dirty && !window.confirm('放弃当前未保存的修改并重新读取磁盘配置？'))
			return;
		try {
			const text = await fs.read(CONF);
			this.editor.setText(text);
			this.configText = text;
			this.dirty = false;
			this.updateEditorButtons();
			try { this.currentConfig = JSON.parse(text); } catch (e) {}
			this.updateWebUi(this.currentConfig);
			this.updateProvidersInfo(this.currentConfig);
			notify('已从磁盘重新读取配置。', 'info');
		} catch (e) {
			ui.addNotification(null, E('p', '读取配置失败：' + (e.message || e)), 'error');
		}
	},

	handleSave: async function() {
		const text = this.editor.textarea.value;
		try {
			JSON.parse(text);
		} catch (e) {
			ui.addNotification('JSON 语法错误', E('p', {}, e.message || String(e)), 'error');
			return;
		}
		this.saveButton.disabled = true;
		this.readButton.disabled = true;
		try {
			await fs.write(CAND, text, 0o600);
			const result = await fs.exec(CTL, [ 'apply' ]);
			if (!result || result.code !== 0) {
				const output = [ (result && result.stderr) || '', (result && result.stdout) || '' ].join('\n').trim();
				ui.addNotification('配置校验失败，未替换当前配置',
					E('pre', { 'class': 'sb-log' }, output || 'sing-box check 未通过'), 'error');
				return;
			}
			this.configText = text;
			this.dirty = false;
			this.updateEditorButtons();
			try { this.currentConfig = JSON.parse(text); } catch (e) {}
			this.updateWebUi(this.currentConfig);
			this.updateProvidersInfo(this.currentConfig);
			const state = await serviceState('sing-box');
			if (!state.running) {
				notify('配置已保存。sing-box 当前未运行。', 'info');
				return;
			}
			ui.addTimeLimitedNotification(null, E('p', '配置已保存，正在热加载 sing-box…'), 5000, 'info');
			try {
				await callInitAction('sing-box', 'reload');
			} catch (e) {
				ui.addNotification(null, E('p', '配置已保存，但热加载失败：' + (e.message || e)), 'warning');
			}
		} catch (e) {
			ui.addNotification(null, E('p', '保存失败：' + (e.message || e)), 'error');
		} finally {
			this.readButton.disabled = false;
			this.updateEditorButtons();
		}
	},

	updateLog: async function(scroll) {
		try {
			const entries = await callLogRead(1500, false, true);
			const lines = [];
			for (const entry of (entries || [])) {
				const msg = entry.msg || '';
				if (!/^sing-box(?:\[\d+\])?: /.test(msg))
					continue;
				lines.push(msg.replace(/\x1b\[[0-9;]*m/g, '').replace(/\r/g, ''));
			}
			const tail = lines.slice(-500);
			this.logBox.replaceChildren();
			for (const line of tail) {
				let cls = '';
				if (/\b(ERROR|FATAL|PANIC)\b/.test(line)) cls = 'sb-error';
				else if (/\bWARN\b/.test(line)) cls = 'sb-warn';
				this.logBox.appendChild(E('span', cls ? { 'class': cls } : {}, line + '\n'));
			}
			if (!tail.length)
				this.logBox.appendChild(E('span', { 'class': 'sb-muted' }, '暂无 sing-box 日志'));
			this.logStatusEl.textContent = '最近 ' + tail.length + ' 条（每 5 秒刷新）';
			if (scroll) this.logBox.scrollTop = this.logBox.scrollHeight;
		} catch (e) {
			this.logBox.replaceChildren(E('span', { 'class': 'sb-error' }, '读取日志失败：' + (e.message || e)));
		}
	}
});
