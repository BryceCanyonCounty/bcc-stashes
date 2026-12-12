fx_version 'cerulean'
game 'rdr3'
rdr3_warning 'I acknowledge that this is a prerelease build of RedM, and I am aware my resources *will* become incompatible once RedM ships.'
lua54 'yes'

name 'bcc-stashes'
description 'Portable persistent storage chests for Feather Framework'
author 'BCC Team'
version '2.0.0'

shared_scripts {
    'config.lua',
    'shared/results.lua'
}

client_scripts {
    'client/main.lua'
}

server_scripts {
    '@feather-mysql/lib/DB.lua',
    'server/main.lua'
}

dependencies {
    'feather-mysql',
    'feather-core',
    'feather-notify',
    'feather-inventory',
    'feather-toolkit'
}
