"NSDocument experiment (chapter 21.5).
 Open this directory as a project in STalkApp.
 STalkApp's Info.plist does not list TextDocument as a document type,
 so File > New / Open… cannot create one;
 the document is created and registered here by hand."

| doc |
doc := TextDocument new.
NSDocumentController sharedDocumentController addDocument: doc.
doc makeWindowControllers.
doc showWindows.
Smalltalk at: #TheDocument put: doc.
