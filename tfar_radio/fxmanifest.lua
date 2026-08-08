fx_version 'cerulean'
game 'gta5'

author 'Antigravity & TFAR Team'
description 'Task Force Arrowhead Radio (TFAR) for FiveM QB-Core'
version '1.0.0'

shared_scripts {
    'config.lua'
}

server_scripts {
    'server/radio_router.lua',
    'server/main.lua',
    'server/debug.lua'
}

client_scripts {
    'client/main.lua',
    'client/repeater.lua',
    'client/debug.lua'
}

ui_page 'html/index.html'

files {
    'html/index.html',
    'html/css/style.css',
    'html/js/app.js',
    'html/js/howler.min.js',
    'html/images/*',
    'html/sounds/*',
    'html/sounds/**/*'
}

lua54 'yes'