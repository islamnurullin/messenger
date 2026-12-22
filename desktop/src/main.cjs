// Главный процесс Electron: окно, трей, уведомления.
//
// Десктоп — не третья кодовая база, а обёртка над той же статической сборкой
// веб-клиента. Поэтому здесь нет ни одного экрана: только окно и то, что браузер
// дать не может, — иконка в трее, системные уведомления, работа после закрытия
// окна.

// Electron — CommonJS-модуль, а проект объявлен как ESM (`"type": "module"`).
// В ESM `import { app } from 'electron'` падает с «does not provide an export
// named 'app'», а `import electron from 'electron'` отдаёт строку с путём к
// бинарнику — так `electron/index.js` ведёт себя вне процесса Electron. Поэтому
// главный процесс лежит в `.cjs` и подключает модули через require.
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');

const { app, BrowserWindow, Menu, Notification, Tray, ipcMain, nativeImage, shell } =
	require('electron');

// Один экземпляр на пользователя: второе окно писало бы в тот же localStorage
// и мешало первому маркерами прочтения.
//
// Каталог данных можно переопределить переменной окружения. Это нужно не «на
// всякий случай»: в некоторых окружениях (ограниченный профиль, запуск под
// песочницей, портативная установка на флешку) запись в %APPDATA% запрещена, и
// без переопределения Electron не может создать даже lock-файл — приложение
// падает на старте с «Lock file can not be created».
if (process.env.MESSENGER_DATA_DIR) {
	app.setPath('userData', path.resolve(process.env.MESSENGER_DATA_DIR));
}

const gotLock = app.requestSingleInstanceLock();
if (!gotLock) {
	app.quit();
}

const isDev = process.argv.includes('--dev');

/** В dev грузим Vite, в собранном виде — статику из web/build. */
const DEV_URL = 'http://127.0.0.1:5173';
const WEB_ROOT = app.isPackaged
	? path.join(process.resourcesPath, 'web')
	: path.join(__dirname, '..', '..', 'web', 'build');

const TRAY_ICON = path.join(__dirname, '..', 'resources', 'tray.png');
const APP_ICON = path.join(__dirname, '..', 'resources', 'icon.png');

/** @type {BrowserWindow | null} */
let mainWindow = null;
/** @type {Tray | null} */
let tray = null;
/** @type {http.Server | null} */
let staticServer = null;

let quitting = false;
let unread = 0;
/** Состояние окна переживает перезапуск: каждый раз открывать 800×600 обидно. */
let windowState = readWindowState();

/**
 * Диагностика главного процесса. По умолчанию молчит: в обычной работе журнал
 * Electron и так пишет в консоль, а лишние строки мешают. Включается
 * переменной окружения MESSENGER_DEBUG=1, когда проверяем уведомления/трей.
 */
function debug(...args) {
	if (process.env.MESSENGER_DEBUG) console.log('[desktop]', ...args);
}

const MIME = {
	'.html': 'text/html; charset=utf-8',
	'.js': 'text/javascript; charset=utf-8',
	'.mjs': 'text/javascript; charset=utf-8',
	'.css': 'text/css; charset=utf-8',
	'.json': 'application/json; charset=utf-8',
	'.svg': 'image/svg+xml',
	'.png': 'image/png',
	'.jpg': 'image/jpeg',
	'.jpeg': 'image/jpeg',
	'.webp': 'image/webp',
	'.ico': 'image/x-icon',
	'.woff': 'font/woff',
	'.woff2': 'font/woff2',
	'.ttf': 'font/ttf',
	'.map': 'application/json; charset=utf-8',
	'.txt': 'text/plain; charset=utf-8'
};

function readWindowState() {
	try {
		const file = path.join(app.getPath('userData'), 'window-state.json');
		const saved = JSON.parse(fs.readFileSync(file, 'utf8'));
		if (typeof saved.width === 'number' && typeof saved.height === 'number') return saved;
	} catch {
		// Файла нет или он битый — это нормальный первый запуск, не ошибка.
	}
	return { width: 1180, height: 820, maximized: false };
}

function saveWindowState() {
	if (!mainWindow || mainWindow.isDestroyed()) return;
	const bounds = mainWindow.getNormalBounds();
	const state = { ...bounds, maximized: mainWindow.isMaximized() };
	try {
		fs.writeFileSync(path.join(app.getPath('userData'), 'window-state.json'), JSON.stringify(state));
	} catch {
		// Нечего делать: потерять размер окна не страшно, уронить выход — страшно.
	}
}

/**
 * Локальный HTTP-сервер над статикой.
 *
 * Почему не `file://`: сборка SvelteKit использует history API и абсолютные
 * пути к ресурсам (`/_app/...`). На `file://` такой путь указывает в корень
 * диска, и страница открывается без стилей. Свой протокол (`app://`) тоже
 * решил бы задачу, но тогда origin перестаёт быть доверенным, а клиент
 * вызывает `crypto.randomUUID()` — он доступен только в secure context.
 * `http://127.0.0.1` — доверенный origin по стандарту, поэтому всё работает
 * без костылей. Порт эфемерный (0) и слушается только loopback.
 */
function startStaticServer(root) {
	return new Promise((resolve, reject) => {
		const resolvedRoot = path.resolve(root);
		const indexFile = path.join(resolvedRoot, 'index.html');

		const server = http.createServer((req, res) => {
			let pathname;
			try {
				pathname = decodeURIComponent(new URL(req.url ?? '/', 'http://127.0.0.1').pathname);
			} catch {
				res.writeHead(400).end('Bad Request');
				return;
			}

			// Защита от выхода за пределы папки сборки: путь из запроса не должен
			// позволять прочитать, например, ../.env.
			const candidate = path.resolve(resolvedRoot, '.' + pathname);
			const inside = candidate === resolvedRoot || candidate.startsWith(resolvedRoot + path.sep);

			let file = inside ? candidate : null;
			if (file) {
				try {
					if (fs.statSync(file).isDirectory()) file = path.join(file, 'index.html');
				} catch {
					file = null;
				}
			}

			// Маршруты вроде /chats/12 не существуют файлом: отдаём оболочку,
			// маршрут разберёт клиент (fallback в svelte.config.js).
			if (!file || !fs.existsSync(file)) file = indexFile;

			fs.readFile(file, (err, data) => {
				if (err) {
					res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
					res.end('Not found');
					return;
				}
				const ext = path.extname(file).toLowerCase();
				res.writeHead(200, {
					'Content-Type': MIME[ext] ?? 'application/octet-stream',
					// Хеши в именах файлов _app/immutable делают кэш безопасным,
					// а index.html кэшировать нельзя — иначе обновление не подхватится.
					'Cache-Control': ext === '.html' ? 'no-cache' : 'public, max-age=31536000, immutable'
				});
				res.end(data);
			});
		});

		server.on('error', reject);
		server.listen(0, '127.0.0.1', () => resolve(server));
	});
}

function trayTooltip() {
	if (unread > 0) return `Messenger — непрочитанных: ${unread}`;
	return 'Messenger';
}

function refreshTray() {
	if (!tray) return;
	tray.setToolTip(trayTooltip());
	tray.setContextMenu(
		Menu.buildFromTemplate([
			{ label: trayTooltip(), enabled: false },
			{ type: 'separator' },
			{ label: 'Открыть Messenger', click: () => showWindow() },
			{ label: 'Свернуть в трей', click: () => mainWindow?.hide() },
			{ type: 'separator' },
			{
				label: 'Выход',
				click: () => {
					quitting = true;
					app.quit();
				}
			}
		])
	);
}

function showWindow() {
	if (!mainWindow) return;
	if (mainWindow.isMinimized()) mainWindow.restore();
	mainWindow.show();
	mainWindow.focus();
}

function createTray() {
	const image = nativeImage.createFromPath(TRAY_ICON);
	tray = new Tray(image.isEmpty() ? nativeImage.createEmpty() : image.resize({ width: 16, height: 16 }));
	tray.on('click', () => {
		// Клик по иконке — переключатель: так ведёт себя Telegram, и это удобнее,
		// чем «клик открывает, а свернуть надо через меню».
		if (mainWindow?.isVisible()) mainWindow.hide();
		else showWindow();
	});
	refreshTray();
}

async function createWindow() {
	mainWindow = new BrowserWindow({
		width: windowState.width,
		height: windowState.height,
		minWidth: 900,
		minHeight: 600,
		show: false,
		title: 'Messenger',
		icon: nativeImage.createFromPath(APP_ICON),
		backgroundColor: '#0f1419',
		webPreferences: {
			preload: path.join(__dirname, 'preload.cjs'),
			// Изоляция контекста и sandbox: страница не получает доступ к Node.js.
			// Всё, что ей нужно от системы, идёт через узкий мост в preload.
			contextIsolation: true,
			nodeIntegration: false,
			sandbox: true,
			spellcheck: true
		}
	});

	mainWindow.once('ready-to-show', () => {
		mainWindow?.show();
		if (windowState.maximized) mainWindow?.maximize();
	});

	// Закрытие окна сворачивает в трей: мессенджер должен продолжать получать
	// сообщения. Выход — только через меню трея или app.quit().
	mainWindow.on('close', (event) => {
		if (quitting) return;
		event.preventDefault();
		saveWindowState();
		mainWindow?.hide();
	});

	mainWindow.on('resize', saveWindowState);
	mainWindow.on('move', saveWindowState);

	mainWindow.on('focus', () => {
		// Подсветка в панели задач больше не нужна, как только окно в фокусе.
		mainWindow?.flashFrame(false);
	});

	// Ссылки наружу открывает браузер, а не наше окно: иначе вход через
	// сторонний сервис оказался бы внутри обёртки без адресной строки.
	mainWindow.webContents.setWindowOpenHandler(({ url }) => {
		if (url.startsWith('http://127.0.0.1') || url.startsWith('http://localhost')) {
			return { action: 'allow' };
		}
		void shell.openExternal(url);
		return { action: 'deny' };
	});

	mainWindow.webContents.on('will-navigate', (event, url) => {
		const allowed = [DEV_URL, staticServerUrl()].filter(Boolean);
		if (allowed.some((base) => url.startsWith(base))) return;
		event.preventDefault();
		void shell.openExternal(url);
	});

	if (isDev) {
		await mainWindow.loadURL(DEV_URL);
		mainWindow.webContents.openDevTools({ mode: 'detach' });
	} else {
		await mainWindow.loadURL(`${staticServerUrl()}/`);
	}
}

function staticServerUrl() {
	const address = staticServer?.address();
	if (!address || typeof address === 'string') return null;
	return `http://127.0.0.1:${address.port}`;
}

function registerIpc() {
	ipcMain.handle('desktop:info', () => ({
		version: app.getVersion(),
		electron: process.versions.electron,
		dev: isDev,
		platform: process.platform
	}));

	/**
	 * Системное уведомление. Приходит из страницы после события в личном
	 * канале. Текст проверяем здесь: мост — граница доверия, страница не должна
	 * иметь возможности подставить что угодно в системный API.
	 */
	ipcMain.handle('desktop:notify', (_event, payload) => {
		const title = typeof payload?.title === 'string' ? payload.title.slice(0, 120) : '';
		const body = typeof payload?.body === 'string' ? payload.body.slice(0, 300) : '';
		const chatId = Number(payload?.chatId);
		debug('notify', { title, body, chatId, supported: Notification.isSupported() });
		if (!title && !body) return false;
		if (!Notification.isSupported()) return false;

		const note = new Notification({
			title: title || 'Messenger',
			body,
			icon: nativeImage.createFromPath(APP_ICON),
			silent: false
		});
		note.on('click', () => {
			showWindow();
			if (Number.isFinite(chatId)) mainWindow?.webContents.send('desktop:open-chat', { chatId });
		});
		note.show();

		// Если окно не в фокусе — мигаем в панели задач: уведомление уведомлением,
		// но на демонстрации второго экрана его легко не заметить.
		if (!mainWindow?.isFocused()) mainWindow?.flashFrame(true);
		return true;
	});

	ipcMain.on('desktop:unread', (_event, count) => {
		unread = Number.isFinite(Number(count)) ? Math.max(0, Number(count)) : 0;
		debug('unread', unread);
		refreshTray();
	});
}

app.on('second-instance', () => showWindow());

app.on('window-all-closed', () => {
	// Не выходим: окно скрыто в трее, приложение продолжает работать.
	// Явный выход — через меню трея.
});

app.on('before-quit', () => {
	quitting = true;
	saveWindowState();
});

app.on('activate', () => showWindow());

app.whenReady().then(async () => {
	// На Windows от этого зависит, под каким именем приложение показывается
	// в уведомлениях и в списке «Открыть с помощью».
	app.setAppUserModelId('ru.messenger.desktop');
	debug('ready', { version: app.getVersion(), userData: app.getPath('userData') });

	if (!isDev) {
		staticServer = await startStaticServer(WEB_ROOT);
	}

	registerIpc();
	await createWindow();
	createTray();
});
