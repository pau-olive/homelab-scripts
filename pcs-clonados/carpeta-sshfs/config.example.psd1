# Copia este fichero como config.psd1 y ajústalo. Es el mismo en todos los PCs.
@{
    Anfitrion        = 'PC-1'           # nombre (COMPUTERNAME) del PC que comparte la carpeta
    AnfitrionIP      = ''               # IP fija de respaldo si el nombre no resuelve en la red (opcional)
    UsuarioAnfitrion = 'Usuario'        # usuario de Windows del anfitrion, administrador
    Carpeta          = 'C:\Compartida'  # carpeta compartida en el anfitrion
    Letra            = 'Z'              # letra de unidad en todos los PCs
}
