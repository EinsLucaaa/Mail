# Google OAuth: iPhone und iPad

Die mobile Bundle-ID ist **dev.lucaaa.mail**. iPhone und iPad verwenden denselben iOS-Client. Der Desktop-Client der Mac-App bleibt unabhängig davon.

## Google Cloud konfigurieren

1. Das gewünschte Projekt in [Google Cloud](https://console.cloud.google.com/) auswählen.
2. **APIs & Dienste → Bibliothek → Gmail API → Aktivieren**.
3. **Google Auth Platform → Branding**: App-Name und Support-E-Mail festlegen.
4. **Audience / Zielgruppe**: bei externer App im Testmodus deine Gmail-Adresse als Testnutzer hinzufügen. Bei Workspace kann die Organisation eigene Vorgaben haben.
5. **Data Access / Datenzugriff**: `https://mail.google.com/` erlauben. Mail verwendet IMAP und SMTP über XOAUTH2; nur `gmail.readonly` reicht dafür nicht. `openid`, `email` und `profile` werden für das eigene Account-Profil angefordert.
6. **Clients → Client erstellen → iOS**. Name beispielsweise „Mail iPhone & iPad“, Bundle-ID **dev.lucaaa.mail**. App Store ID kann für lokale Builds leer bleiben. App Check ist für diesen lokalen PKCE-Flow nicht eingebunden; nicht als Voraussetzung einschalten.
7. Prüfe beim bestehenden Client, dass genau diese Bundle-ID eingetragen ist. Ein Desktop- oder Web-Client passt nicht.

Die angegebene öffentliche Client-ID ist in [Mobile/GoogleOAuth.xcconfig](../Mobile/GoogleOAuth.xcconfig) hinterlegt. **Keinen Client Secret** in die iOS-App einbauen.

## Redirect / URL-Schema

Für einen iOS-Client gibt es kein Feld für die Web-„Authorized redirect URIs“. Mail registriert stattdessen das umgedrehte Client-ID-Schema in `Info.plist`:

```
com.googleusercontent.apps.1022008814133-qkjehjd92q6n702a6h5o4q43qmmttrt9
```

Der vollständige Callback lautet:

```
com.googleusercontent.apps.1022008814133-qkjehjd92q6n702a6h5o4q43qmmttrt9:/oauthredirect
```

Er wird vom Build eingetragen. Kein `localhost`/Loopback-Redirect für iOS, keine separate Registrierung für iPadOS und kein Web-Client-Secret. Die App verwendet `ASWebAuthenticationSession`, State-Validierung und PKCE (S256). Tokens bleiben im Geräte-Keychain.

## Bauen und anmelden

```sh
./scripts/build-ios.sh
# Für ein angeschlossenes Gerät mit bereits eingerichtetem Xcode Personal Team:
APPLE_TEAM_ID=DEINE_TEAM_ID ./scripts/build-ios.sh device
```

In Mail: **Account hinzufügen → Gmail-Adresse eingeben → Servereinstellungen finden → Google OAuth → Beim Anbieter anmelden**. Google-Anmeldung und Zustimmung im Systemdialog abschließen, anschließend die Verbindung prüfen und den Account speichern. Es wird niemals automatisch eine Nachricht gesendet.

Bei einer anderen Registrierung `Mobile/GoogleOAuth.xcconfig` anpassen oder `GOOGLE_IOS_CLIENT_ID=… ./scripts/build-ios.sh` verwenden. Nach einer Client-ID-Änderung neu bauen, weil das Callback-Schema eine Build-Einstellung ist. In der App gespeicherte ID und im Build registriertes Schema müssen zusammenpassen.

Der Login wird mit echten Provider-Dialogen gestartet. Erfolgreicher Tokenaustausch und Zugriff auf dein Postfach können erst nach deiner Google-Zustimmung live bestätigt werden. Google kann bei eingeschränkten Gmail-Scopes Warnungen anzeigen oder für öffentliche Verteilung eine Verifizierung verlangen. Im Testmodus können Refresh-Tokens nach sieben Tagen ablaufen.

Quellen: [Google OAuth für native Apps](https://developers.google.com/identity/protocols/oauth2/native-app), [Gmail IMAP/SMTP OAuth](https://developers.google.com/workspace/gmail/imap/xoauth2-protocol).
