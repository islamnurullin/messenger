import adapter from '@sveltejs/adapter-static';
import { vitePreprocess } from '@sveltejs/vite-plugin-svelte';

/**
 * Сборка статическая, а не серверная.
 *
 * Мессенджер не рендерит страницы на сервере ради поисковиков: за авторизацией
 * всё равно пусто. Зато статическая сборка — это папка файлов, которую
 * одинаково грузят `npm run preview` и Electron. Одна сборка на два клиента
 * вместо второй кодовой базы.
 *
 * `fallback: 'index.html'` нужен из-за маршрутов вида `/chats/12`: на диске
 * такого файла нет, и без запасной страницы переход по прямой ссылке дал бы
 * 404. С ним отдаётся оболочка, а маршрут разбирает уже клиент.
 */
/** @type {import('@sveltejs/kit').Config} */
const config = {
	preprocess: vitePreprocess(),
	kit: {
		adapter: adapter({
			pages: 'build',
			assets: 'build',
			fallback: 'index.html',
			precompress: false,
			strict: false
		})
	}
};

export default config;
