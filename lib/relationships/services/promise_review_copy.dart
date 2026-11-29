import '../../services/neura_language.dart';

/// Localized consent text; never translates or rewrites the commitment.
class PromiseReviewCopy {
  const PromiseReviewCopy({
    required this.offer,
    required this.review,
    required this.title,
    required this.body,
    required this.decline,
    required this.save,
    required this.saved,
    required this.failure,
    required this.expired,
  });
  final String offer;
  final String review;
  final String title;
  final String body;
  final String decline;
  final String save;
  final String saved;
  final String failure;
  final String expired;
  static PromiseReviewCopy forLanguage(NeuraLanguage language) =>
      _all[language]!;
  static const _all = <NeuraLanguage, PromiseReviewCopy>{
    NeuraLanguage.en: PromiseReviewCopy(
      offer: "Would you like to review this commitment?",
      review: "Review",
      title: "Save this commitment?",
      body:
          "This saves only the commitment shown above to your local promise list. That list is encrypted on this device. It does not set a reminder or send a message.",
      decline: "No thanks",
      save: "Save commitment",
      saved: "Saved. You can change or drop it in your promises.",
      failure: "The commitment could not be saved on this device.",
      expired: "This review has expired. Nothing was saved.",
    ),
    NeuraLanguage.es: PromiseReviewCopy(
      offer: "¿Quieres revisar este compromiso?",
      review: "Revisar",
      title: "¿Guardar este compromiso?",
      body:
          "Solo se guarda el compromiso que aparece arriba en tu lista local de compromisos. La lista se guarda cifrada en este dispositivo. No se programa ningún recordatorio ni se envía ningún mensaje.",
      decline: "No, gracias",
      save: "Guardar compromiso",
      saved:
          "Guardado. Puedes cambiarlo o descartarlo en tu lista de compromisos.",
      failure: "No se pudo guardar el compromiso en este dispositivo.",
      expired: "Esta revisión ha caducado. No se ha guardado nada.",
    ),
    NeuraLanguage.it: PromiseReviewCopy(
      offer: "Vuoi rivedere questo impegno?",
      review: "Rivedi",
      title: "Salvare questo impegno?",
      body:
          "Viene salvato solo l’impegno mostrato qui sopra nel tuo elenco locale di impegni. L’elenco è conservato in forma cifrata su questo dispositivo. Non viene impostato alcun promemoria né inviato alcun messaggio.",
      decline: "No, grazie",
      save: "Salva impegno",
      saved:
          "Salvato. Puoi modificarlo o rimuoverlo dal tuo elenco di impegni.",
      failure: "Non è stato possibile salvare l’impegno su questo dispositivo.",
      expired: "Questa revisione è scaduta. Non è stato salvato nulla.",
    ),
    NeuraLanguage.de: PromiseReviewCopy(
      offer: "Möchtest du diese Zusage prüfen?",
      review: "Prüfen",
      title: "Diese Zusage speichern?",
      body:
          "Nur die oben gezeigte Zusage wird in deiner lokalen Zusagenliste gespeichert. Die Liste wird verschlüsselt auf diesem Gerät gespeichert. Es wird keine Erinnerung eingerichtet und keine Nachricht gesendet.",
      decline: "Nein, danke",
      save: "Zusage speichern",
      saved:
          "Gespeichert. Du kannst die Zusage in deiner Liste ändern oder verwerfen.",
      failure: "Die Zusage konnte auf diesem Gerät nicht gespeichert werden.",
      expired: "Diese Prüfung ist abgelaufen. Es wurde nichts gespeichert.",
    ),
    NeuraLanguage.fr: PromiseReviewCopy(
      offer: "Veux-tu vérifier cet engagement ?",
      review: "Vérifier",
      title: "Enregistrer cet engagement ?",
      body:
          "Seul l’engagement affiché ci-dessus est enregistré dans ta liste locale d’engagements. La liste est chiffrée sur cet appareil. Aucun rappel n’est programmé et aucun message n’est envoyé.",
      decline: "Non merci",
      save: "Enregistrer l’engagement",
      saved:
          "Enregistré. Tu peux modifier ou abandonner cet engagement dans ta liste.",
      failure: "Impossible d’enregistrer cet engagement sur cet appareil.",
      expired: "Cette vérification a expiré. Rien n’a été enregistré.",
    ),
  };
}
