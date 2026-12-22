import { browser } from '$app/environment';
import { goto } from '$app/navigation';
import { page } from '$app/state';
import { desktop, isDesktop } from '$lib/desktop';
import { auth } from '$lib/auth.svelte';
import { chatTitle, chats } from '$lib/chats.svelte';
import { realtime } from '$lib/realtime.svelte';

/**
 * Системные уведомления и счётчик в трее.
 *
 * Всё, чего у браузера нет, собрано здесь: приложение подписывается на личный
 * канал `user:<id>`, где сервер сообщает о каждом новом сообщении в любом чате —
 * даже в том, который не открыт. В браузере этот модуль тихо простаивает.
 *
 * Почему личный канал, а не канал чата: подписки на чаты живут только пока
 * открыт диалог, а уведомление нужно как раз тогда, когда он закрыт.
 */

/**
 * Счётчики непрочитанных по чатам — только для подсказки трея.
 *
 * Обычный Map, а не `$state`: значение читается в момент записи в трей,
 * реактивность здесь не нужна и только путала бы.
 */
const unreadByChat = new Map<number, number>();

let started = false;
/** Отписка от личного канала: без неё после выхода обработчик остался бы в памяти. */
let stopListening: (() => void) | null = null;

/** Чат, который сейчас открыт на экране: уведомлений по нему не показываем. */
function openChatId(): number | null {
	const match = /^\/chats\/(\d+)$/.exec(page.url.pathname);
	return match ? Number(match[1]) : null;
}

function currentTotal(): number {
	let total = 0;
	for (const count of unreadByChat.values()) total += count;
	return total;
}

function syncTray(): void {
	desktop?.setUnread(currentTotal());
}

/** Отметка «прочитано» стирает счётчик конкретного чата. */
export function markChatSeen(chatId: number): void {
	if (!unreadByChat.delete(chatId)) return;
	syncTray();
}

/**
 * Запуск слушателя. Идемпотентен: вызывается из макета на каждую навигацию,
 * а подписка должна открыться один раз.
 */
export async function startDesktopBridge(): Promise<void> {
	if (!browser || !isDesktop || !desktop || started) return;
	if (!auth.isAuthenticated || !auth.user) return;
	started = true;

	// Локальная ссылка: внутри колбэка TypeScript уже не знает, что проверка
	// выше выполнилась, и считает `desktop` потенциально пустым.
	const bridge = desktop;
	const userId = auth.user.id;

	// Название чата берётся из общего списка. Если приложение стартовало сразу
	// на странице чата (или из уведомления), список ещё не загружен — без него
	// в заголовке уведомления оказался бы «Чат #14».
	void chats.load();

	await realtime.subscribe(`user:${userId}`);

	stopListening = realtime.onChatEvent((event) => {
		if (event.type !== 'chat.message') return;

		const chatId = Number(event.chat_id);
		if (!Number.isFinite(chatId)) return;

		// Открытый чат читается сразу — считать его непрочитанным незачем.
		if (chatId === openChatId()) return;

		const message = (event.message ?? {}) as { seq?: number; body?: string };
		unreadByChat.set(chatId, (unreadByChat.get(chatId) ?? 0) + 1);
		syncTray();

		const found = chats.items.find((chat) => chat.id === chatId);
		const title = found ? chatTitle(found) : `Чат #${chatId}`;
		void bridge.notify({
			title,
			body: message.body ? message.body : 'Новое сообщение',
			chatId
		});
	});
}

/** Клик по уведомлению открывает нужный чат. */
export function startOpenChatListener(): () => void {
	if (!browser || !desktop) return () => {};
	return desktop.onOpenChat(({ chatId }) => {
		if (!Number.isFinite(chatId)) return;
		markChatSeen(chatId);
		void goto(`/chats/${chatId}`);
	});
}

/** Выход из аккаунта: счётчики и подписка больше не принадлежат пользователю. */
export function resetDesktopState(): void {
	if (!started && unreadByChat.size === 0) return;
	started = false;
	stopListening?.();
	stopListening = null;
	unreadByChat.clear();
	syncTray();
}
