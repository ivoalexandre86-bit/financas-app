/// Fuso horário IANA do aparelho (ex.: "America/Sao_Paulo"), quando se sabe.
String? browserTimeZone() => null;

/// Tira [names] da barra de endereço sem recarregar a página.
void removeQueryParams(List<String> names) {}

/// Recarrega a página (versão web).
void reloadPage() {}

/// Mostra a tela de abertura da página com [text] (versão web).
void showLoadingSplash(String text) {}

/// Tira a tela de abertura da página (versão web).
void hideLoadingSplash() {}

/// Guarda a versão que abriu, para a próxima abertura saber se há uma nova
/// (versão web).
void rememberOpenVersion(String buildId) {}
