# Create a project

A project bundles applications, the shared folder in SCS Drive, and the team. Every application belongs to a project. You are the owner.

On **Projekte**, **Projekt anlegen** is at the top. The same button is the plus next to **Projekte** in the sidebar.

![Project list with search, Projekt anlegen, and the robert Demo card](images/03-dashboard.png)

The card shows the name, tags of the applications inside, the date, and your initials. A click on the card opens the project.

## Wizard

**Projekt anlegen** opens a wizard. Nothing is saved until you choose **Projekt anlegen** on the last page. Closing the window before that discards everything.

How many steps you see depends on whether you select applications. Without applications there are four steps. Each selected application adds a step for naming it.

### 1. Name and note

![Create Project, label and note step](images/05-projekt-wizard-name.png)

- **Bezeichnung** is the project name. It must be unique across the platform, and it becomes the name of the project folder in Nextcloud.
- **Notiz** is free text. It shows later on the project page.

**Weiter** goes to the next step. **← Zurück** is disabled on the first page.

### 2. Choose applications

![Applications in the wizard, WissKI selected](images/06-projekt-wizard-anwendungen.png)

Select one or more cards. A second click clears the selection. **Skip**, or **Weiter** with nothing selected, leaves the project without applications. You can add applications later on the project page.

| Application | For | How often |
|---|---|---|
| **JupyterHub** (Datenanreicherung) | Notebooks and computing, the project's shared folder | once per project |
| **WebProtégé** (Ontologiemanagement) | the project's ontology | once per project |
| **WissKI** (Datenmanagement) | an environment for collection data, with its own database and triplestore | more than once |
| **SQL-Datenbank** (Datenbank) | your own relational database, in addition to WissKI | more than once |
| **Triplestore** (Datenbank) | your own triplestore, in addition to WissKI | more than once |

The book icon on a card opens the short help for that application.

### 3. Name the application

If you selected at least one card, a form follows for each.

![Naming WissKI: label and notes](images/07-projekt-wizard-wisski.png)

For **WissKI** and **JupyterHub** the **Bezeichnung** is at most 25 characters. The application address is built from it and appears under the field once the name has been checked. **Notizen** are optional. **Skip** drops this one application. **Weiter** has the server check the entries first: is the name still free, is your Nextcloud account connected (WissKI)? If something is wrong, the message appears above the form and the step stays open. The project does not exist yet at this point.

SQL database and triplestore ask for a label and notes in the same way. A WissKI environment already includes a database and a triplestore. The two cards below those are extra, standalone applications.

### 4. Invite people

![Invitation in the wizard: username or email and Hinzufügen](images/08-projekt-wizard-mitglieder.png)

Enter the **Username oder E-Mail** of someone who already has an SCS account, and choose **Hinzufügen**. The invitation is sent only when you actually create the project. You can pass the step with **Skip** or with **Weiter** and an empty field, and invite people later on the project page. How they accept is described in [Project members](members.md).

### 5. Check and create

![Check with no applications and no people](images/09-projekt-wizard-pruefen.png)

The check lists name, note, applications, and people. In the picture, applications and people are empty because both steps were skipped. If you selected any, they are listed here.

**Projekt anlegen** creates the project, starts the selected applications, and sends the invitations. WissKI needs several minutes for that. The project page shows progress on the cards (**Läuft**, **Startet**, **Gestoppt**).

## Demo project

If your platform offers a demo project, you get it when your account is approved. It is created on the first sign-in, already during the introduction, and you do not choose it. It includes WissKI, JupyterHub, and WebProtégé, with sample data. Setup takes a few minutes. There is no second demo project per account. You still create a project of your own with **Projekt anlegen**.

The result looks like this:

![Project page robert Demo with JupyterHub, WissKI, WebProtégé, notes, team, and files](images/04-demoprojekt.png)

At the top right are the status **Demo**, the version, and **Demo zurücksetzen**.

While the demo is being set up or reset, the panel shows what is happening: since when it is queued, the current step, or that it waits for the WissKI installation and when it tries again. Until the demo is ready, the application cards and **Go to file system** cannot be clicked yet; the page reloads by itself when it is done. If setup fails, the panel shows the step it failed at; then reset the demo. If it says the WissKI of the demo is incomplete, delete that WissKI in the project first, then reset the demo. On the dashboard, hover over the demo badge to see the same line.

!!! warning "Reset the demo"
    Reset overwrites every change in the WissKI, the databases, the triplestores, the Jupyter home directory, the team folder, and the WebProtégé ontology of this project with the demo data. Applications you added yourself stay. This cannot be undone.

Deleting the demo project deletes the WissKI of the demo with its database and triplestore as well, along with JupyterHub, WebProtégé and the team folder. So do your other WissKI instances, databases and triplestores in the project. Applications that another member added stay and only lose the link to the project. On your next sign-in, you get a new demo. While the demo job is working on a step, the demo cannot be deleted; try again once the step is done.
