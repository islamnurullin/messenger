/**
 * Мост в десктоп-клиент.
 *
 * В обычном браузере `window.messengerDesktop` нет, и весь модуль сводится к
 * паре проверок `null`. Поэтому один и тот же код веб-клиента работает и в
 * браузере, и внутри Electron — без отдельной сборки и без ветвлений в UI.
 */

export interface DesktopInfo {
	version: string;
	electron: string;
	dev: boolean;
	platform: string;
}

export interface DesktopBridge {
	isDesktop: true;
	info(): Promise<DesktopInfo>;
	notify(payload: { title?: string; body?: string; chatId?: number }): Promise<boolean>;
	setUnread(count: number): void;
	onOpenChat(handler: (payload: { chatId: number }) => void): () => void;
}

declare global {
	interface Window {
		messengerDesktop?: DesktopBridge;
	}
}

/** Мост, если страница открыта в Electron, иначе `null`. */
export const desktop: DesktopBridge | null =
	typeof window !== 'undefined' ? (window.messengerDesktop ?? null) : null;

/** Признак запуска внутри десктоп-клиента. */
export const isDesktop = desktop !== null;
