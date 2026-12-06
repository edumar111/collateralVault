/** Theme constants shared by the server layout (init script) and the client toggle. */

/** localStorage key of the explicit theme choice (absent: follow the system). */
export const THEME_STORAGE_KEY = "cv-theme";

/** Runs in <head> before paint so a stored choice never flashes the other theme. */
export const THEME_INIT_SCRIPT = `try{var t=localStorage.getItem("${THEME_STORAGE_KEY}");if(t==="light"||t==="dark")document.documentElement.dataset.theme=t}catch(e){}`;
