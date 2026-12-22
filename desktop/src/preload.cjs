// Мост между страницей и системой.
//
// Страница живёт в изолированном контексте без доступа к Node.js — это защита
// от XSS: даже если в переписку попадёт исполняемый код, он не сможет читать
// файлы или запускать процессы. Всё, что странице действительно нужно от
// системы, перечислено здесь явно и узко.
//
// Файл в CommonJS (.cjs) намеренно: при `sandbox: true` Electron загружает
// preload без поддержки ES-модулей, и `import` в нём не работает.

const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('messengerDesktop', {
	/** Признак того, что мы внутри Electron, а не в обычном браузере. */
	isDesktop: true,

	/** Версии для страницы «Состояние»: видно, что запущено. */
	info: () => ipcRenderer.invoke('desktop:info'),

	/**
	 * Системное уведомление о новом сообщении.
	 * @param {{ title?: string, body?: string, chatId?: number }} payload
	 */
	notify: (payload) => ipcRenderer.invoke('desktop:notify', payload),

	/** Сколько непрочитанных: число уходит в подсказку трея. */
	setUnread: (count) => ipcRenderer.send('desktop:unread', count),

	/**
	 * Клик по уведомлению. Обработчик получает { chatId } и должен открыть чат.
	 * Возвращает функцию отписки — иначе при каждой навигации обработчики
	 * копились бы и одно уведомление открывало несколько чатов.
	 */
	onOpenChat: (handler) => {
		const listener = (_event, payload) => handler(payload);
		ipcRenderer.on('desktop:open-chat', listener);
		return () => ipcRenderer.removeListener('desktop:open-chat', listener);
	}
});
