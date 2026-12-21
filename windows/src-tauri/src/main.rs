// En la versión final no se abre una consola al lado de la ventana.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

fn main() {
    hush_lib::run();
}
