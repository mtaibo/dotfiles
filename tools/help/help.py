"""help: lists the commands of these dotfiles and explains each one."""

import difflib
import shutil
import sys
import textwrap
from dataclasses import dataclass, field

from cli import accent, bold, dim, warn


@dataclass
class Tool:
    name: str
    group: str
    short: str
    about: str
    uses: list[tuple[str, str]]
    notes: list[str] = field(default_factory=list)
    program: str = ""  # what has to be installed, when `name` is an alias
    where: str = "todos los equipos"

    @property
    def here(self) -> bool:
        return shutil.which(self.program or self.name) is not None


TOOLS = [
    Tool(
        "desktop", "Equipos", "enciende, apaga y cambia de modo el sobremesa",
        "Enciende el sobremesa desde cualquier sitio (a través de la Raspberry), lo apaga y enseña cómo está. En el propio sobremesa también cambia entre el modo local, con su pantalla y su teclado, y el remoto, para usarlo por SSH o Moonlight.",
        [
            ("desktop", "abre el menú"),
            ("desktop on [miguel|pablo]", "lo enciende en modo remoto con esa sesión"),
            ("desktop off", "lo apaga; si alguien está jugando, avisa antes"),
            ("desktop status", "abre su monitor en vivo, con quién lo usa y qué hace"),
            ("desktop chrome", "abre Chrome en su pantalla, para que lo use Claude"),
            ("desktop change [local|remoto]", "cambia de modo sin reiniciar (solo en el sobremesa)"),
        ],
        ["En modo remoto se apaga solo tras 30 min sin que nadie lo use."],
        where="el sobremesa, el Mac y la Raspberry",
    ),
    Tool(
        "goto", "Equipos", "entra por SSH en otro equipo",
        "Entra por SSH en cualquiera de tus equipos desde cualquiera de los otros: busca su dirección y usa la clave que haya en este. Si el sobremesa está apagado, te ofrece encenderlo. También gestiona las claves SSH: quién puede entrar, añadir, quitar y renovar.",
        [
            ("goto", "abre el menú, con los equipos y si se puede entrar"),
            ("goto desktop", "entra en el sobremesa"),
            ("goto mac", "entra en el Mac"),
            ("goto pi", "entra en la Raspberry"),
            ("goto pi <comando>", "ejecuta solo ese comando allí"),
            ("goto claves", "enseña qué claves entran, cuándo se usaron y qué equipos están al día"),
            ("goto claves añadir [nombre]", "autoriza la clave pública de un móvil u otro aparato"),
            ("goto claves quitar [nombre]", "esa clave deja de entrar en todos"),
            ("goto claves renovar", "cambia la clave de este equipo sin quedarte fuera"),
            ("goto claves aplicar", "hace update en los equipos que no estén al día"),
        ],
        ["Los cambios se suben a GitHub y llegan a cada equipo con update: uno apagado sigue aceptando las claves quitadas hasta entonces."],
    ),
    Tool(
        "mac", "Equipos", "deja el Mac trabajando con la tapa cerrada",
        "Mantiene el MacBook despierto con la tapa cerrada, para dejar a Claude u otra cosa trabajando y entrar por SSH. Vigila la temperatura y la batería, y lo deja dormir si algo va mal.",
        [
            ("mac", "abre el menú"),
            ("mac on [2h | 90m]", "lo activa, si quieres solo durante un rato; si duerme, cuando despierte"),
            ("mac off", "vuelve a dormirse al cerrar la tapa"),
            ("mac status", "enseña cómo está"),
            ("mac claude", "abre las sesiones de Claude del Mac"),
            ("mac keychain", "desbloquea el llavero al entrar por SSH, para git, gh y firmar apps"),
        ],
        where="el Mac, el sobremesa y la Raspberry",
    ),
    Tool(
        "crc", "Equipos", "sesiones de Claude de todos los equipos",
        "Reúne las sesiones de Claude que siguen vivas con la terminal cerrada, en este equipo y en los demás. Desde el menú se entra en ellas, se cierran o se empieza una nueva, que también se puede seguir desde el móvil.",
        [
            ("crc", "abre el menú"),
            ("crc start [opciones]", "nueva sesión en esta carpeta"),
            ("crc catch", "recoge las que dejaste con /bg"),
            ("crc close", "cierra todas las de este equipo"),
        ],
    ),
    Tool(
        "status", "Equipos", "monitor en vivo de este equipo",
        "Quién lo está usando y qué hace, temperaturas, carga, memoria, discos, red y procesos a pantalla completa, al momento. Se cierra con q.",
        [
            ("status", "abre el monitor"),
            ("status --once", "lo imprime una vez y sale"),
        ],
    ),
    Tool(
        "update", "Dotfiles", "pone este equipo al día",
        "Baja los últimos cambios de los dotfiles de GitHub y los aplica en este equipo. Si tienes cambios sin subir, los conserva encima de los nuevos.",
        [
            ("update", "baja los cambios y los aplica"),
            ("update --no-pull", "aplica lo que hay aquí, sin bajar nada"),
            ("update --aside", "aparta tus cambios en una rama y se queda con lo de GitHub"),
            ("update -v", "enseña todo lo que hace Nix"),
            ("update -y", "no pregunta aunque alguien esté jugando"),
            ("dotfiles log", "abre el registro de la última vez"),
        ],
        program="dotfiles",
    ),
    Tool(
        "version", "Dotfiles", "qué versión tiene este equipo",
        "Enseña la versión instalada de los dotfiles y si hay cambios sin aplicar.",
        [("version", "enseña la versión")],
        program="dotfiles",
    ),
    Tool(
        "pull", "Dotfiles", "git pull de todos tus repos",
        "Hace git pull en todos los repos de GitHub de ~/workspace y en los dotfiles. Lo que no puede actualizar limpiamente lo deja como estaba y lo dice al final, con el comando para arreglarlo.",
        [("pull", "actualiza todos los repos")],
        ["En los dotfiles solo baja los cambios: para aplicarlos está update."],
    ),
    Tool(
        "help", "Dotfiles", "esta ayuda",
        "Lista los comandos propios de estos dotfiles y explica cada uno.",
        [("help", "la lista"), ("help <comando>", "qué hace y cómo se usa")],
    ),
    Tool(
        "keys", "Contraseñas", "tus contraseñas de Bitwarden",
        "Busca, copia, crea y edita lo que hay en Bitwarden sin salir de la terminal: contraseñas, códigos 2FA, tarjetas y notas. No guarda nada por su cuenta. La primera vez pide la cuenta.",
        [
            ("keys", "abre el menú: escribe para buscar, Intro copia la contraseña"),
            ("keys <nombre>", "copia su contraseña"),
            ("keys <nombre> usuario", "copia el usuario"),
            ("keys <nombre> codigo", "copia el código 2FA"),
            ("keys nueva", "guarda una entrada nueva"),
            ("keys generar [largo]", "copia una contraseña al azar"),
            ("keys sync", "trae los cambios de otros aparatos"),
            ("keys bloquear", "cierra la bóveda"),
            ("keys cuenta", "cambia de cuenta"),
        ],
        ["Lo copiado se borra del portapapeles a los 30 s, y la bóveda se cierra sola tras 15 min sin usarla.", "Las passkeys no funcionan desde la terminal: para eso está la extensión."],
        where="el sobremesa, el portátil y el Mac, solo en la cuenta de Miguel",
    ),
    Tool(
        "gta6", "Juegos", "GTA VI: jugar, horas y partidas guardadas",
        "Lanza GTA VI en el sobremesa y lleva las horas, los logros y las copias de la partida. En los demás equipos enseña lo que publica el sobremesa.",
        [
            ("gta6", "abre el menú"),
            ("gta6 horas", "horas jugadas"),
            ("gta6 play", "lanza el juego (solo en el sobremesa)"),
            ("gta6 save", "copia la partida (solo en el sobremesa)"),
            ("gta6 stop", "cierra el juego (solo en el sobremesa)"),
            ("gta6 download", "baja la última copia de la partida"),
        ],
        where="el sobremesa, el Mac y la Raspberry",
    ),
]


def columns() -> int:
    return min(88, shutil.get_terminal_size().columns)


def print_wrapped(text: str, indent: str = "  ") -> None:
    for line in textwrap.wrap(text, max(20, columns() - len(indent))):
        print(f"{indent}{line}")


def print_rows(rows: list[tuple[str, str]]) -> None:
    """Command and explanation side by side, or one under the other when they don't fit."""
    size = max(len(name) for name, _ in rows)
    wide = size + 6 + max(len(text) for _, text in rows) <= shutil.get_terminal_size().columns
    for name, text in rows:
        if wide:
            print(f"    {accent(name)}{' ' * (size - len(name))}  {text}")
        else:
            print(f"    {accent(name)}")
            for line in textwrap.wrap(text, max(20, columns() - 6)):
                print(f"      {dim(line)}")


def show_list() -> int:
    print(f"\n  {bold('Comandos')}  {dim('los propios de estos dotfiles')}\n")
    here = [tool for tool in TOOLS if tool.here]
    size = max(len(tool.name) for tool in TOOLS)
    for group in dict.fromkeys(tool.group for tool in here):
        print(f"  {dim(group)}")
        for tool in here:
            if tool.group == group:
                room = max(10, shutil.get_terminal_size().columns - size - 6)
                lines = textwrap.wrap(tool.short, room)
                print(f"    {accent(tool.name)}{' ' * (size - len(tool.name))}  {lines[0]}")
                for line in lines[1:]:
                    print(f"{' ' * (size + 6)}{line}")
        print()
    missing = [tool.name for tool in TOOLS if not tool.here]
    if missing:
        print_wrapped(f"No están en este equipo: {', '.join(missing)}")
        print()
    print(f"  {accent('›')} {bold('help <comando>')} explica cada uno\n")
    return 0


def show_tool(tool: Tool) -> int:
    print(f"\n  {bold(tool.name)}  {dim(tool.short)}\n")
    print_wrapped(tool.about)
    print(f"\n  {dim('Uso')}")
    print_rows(tool.uses)
    if tool.notes:
        print()
        for note in tool.notes:
            print_wrapped(note)
    print()
    print(f"  {dim(f'Está en {tool.where}')}\n")
    return 0


def main(argv: list[str]) -> int:
    if not argv or argv[0] in ("-h", "--help"):
        return show_list()
    name = argv[0].lower()
    tools = {tool.name: tool for tool in TOOLS} | {"dotfiles": next(tool for tool in TOOLS if tool.name == "update")}
    if name in tools:
        return show_tool(tools[name])
    close = difflib.get_close_matches(name, tools, 1)
    if close:
        hint = f"¿Querías decir {bold(f'help {close[0]}')}?"
    elif shutil.which(name):
        hint = f"No es de estos dotfiles: prueba {bold(f'{name} --help')} o {bold(f'man {name}')}"
    else:
        hint = f"{bold('help')} enseña la lista"
    print(f"\n  {warn('!')} No conozco «{name}»\n  {accent('›')} {hint}\n", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
