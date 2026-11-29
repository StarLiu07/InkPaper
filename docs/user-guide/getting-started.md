# Getting Started with InkPaper

Welcome! This guide will help you get up and running with InkPaper in just a few minutes.

---

## 📥 Installation

### Android

1. Download APK from [GitHub Releases](https://github.com/liudengxing/InkPaper/releases)
2. Enable "Install from Unknown Sources" if prompted
3. Install and open InkPaper

---

## 🚀 First Launch

### 1. Welcome Screen

When you first open InkPaper, you start in local mode: notes are stored on your device and the app does not connect to any note server.

#### Local Mode
- ✅ No setup required
- ✅ Notes stored on your device
- ✅ Take notes offline. Memos import, optional automatic WebDAV backup, and other online features require a connection

**Choose this if:**
- You want to start immediately
- You value privacy and offline access

#### Coming from Memos?

InkPaper stores notes on your device. If you used Memos before, open **Backup & Import → Import from Memos** and read your old notes into the app once. Attachments downloaded during that import are available offline; ordinary external links in note content still need a network connection.

### 2. Privacy Policy

Read and accept the privacy policy to continue.

### 3. Grant Permissions (When Needed)

InkPaper may request permissions for:
- 🎤 **Microphone**: For voice input
- 📷 **Camera**: For taking photos
- 🖼️ **Photos**: For uploading images
- 🔔 **Notifications**: For reminders

*You can grant these later when you use the features.*

---

## 📝 Creating Your First Note

### Step 1: Tap the + Button

Look for the floating **+** button at the bottom of the screen.

### Step 2: Write Your Note

```markdown
# My First Note

This is my first note in InkPaper!

I can use **bold** and *italic* text.

- [ ] Try voice input
- [ ] Add an image
- [ ] Create a tag
```

### Step 3: Add Tags

Tags help organize your notes. Add them at the end:

```markdown
#getting-started #important
```

### Step 4: Save

Notes save automatically! Tap the back arrow to return to the list.

---

## 🎯 Essential Features

### Voice Input 🎤

1. Tap the microphone icon in the editor
2. Speak clearly
3. Your speech converts to text automatically
4. Edit as needed

**Tips:**
- Use in quiet environments for best results
- Speak naturally, don't rush
- Works in Chinese and English

### Todo Lists ✅

Create interactive todo lists:

```markdown
- [ ] Incomplete task
- [x] Completed task
- [ ] Another task
```

**Tap the checkbox** to toggle completion status!

### Adding Images 📷

1. Tap the camera icon in the editor
2. Choose:
   - 📷 Take Photo
   - 🖼️ Choose from Gallery
3. Image uploads automatically
4. Long press any image to save it

### Tags 🏷️

Organize with tags:

```markdown
#work #personal #ideas #urgent
```

- Tap a tag to see all notes with that tag
- View all tags in Settings → Tags

### Search 🔍

1. Tap the search icon (🔍)
2. Type your query
3. Search across:
   - Note titles
   - Note content
   - Tags

---

## 🎨 Customizing InkPaper

### Change Theme

**Settings → Preferences → Appearance**

- ☀️ Light Mode
- 🌙 Dark Mode
- 🔄 Auto (Follow System)

### Change Font

**Settings → Preferences → Font**

**Sizes:**
- Small
- Standard (default)
- Large
- Extra Large

**Fonts:**
- SF Pro Display
- Source Han Sans
- Source Han Serif
- Kaiti Style
- Zcool XiaoWei
- Zcool QingKe

### Change Language

**Settings → Preferences → Language**

- 🇨🇳 Chinese
- 🇺🇸 English

---

## 🔁 Migrating Notes from Memos (Optional)

If you used Memos before, you can read those notes into InkPaper once. This is an import, not a sync: after it finishes, nothing keeps talking to the old server.

### Step 1: Open the import screen

**Backup & Import → Import from Memos**

### Step 2: Fill in the connection

1. Server address, for example `https://your-domain.com`
2. Access token from your Memos account
3. Pick a read limit — the size of the complete note list you are willing to read

The token is only used for this import session and is not stored afterwards.

### Step 3: Read the list and write

- The app reads the note list first; if the list does not fit the limit you chose, nothing is written and you can raise the limit and retry
- Attachments are downloaded to this device during the import, so they stay available offline
- Ordinary external links in note content still need a network connection
- Notes already in the app are skipped, so a repeated import does not overwrite your local edits
- Notes whose attachments could not be completed are skipped as a whole and reported, so you can retry

## 📚 Next Steps

Now that you're set up, explore these features:

### Week 1: Basics
- [ ] Create 5-10 notes
- [ ] Try voice input
- [ ] Add images to notes
- [ ] Organize with tags
- [ ] Use todo lists

### Week 2: Organization
- [ ] Try search function
- [ ] Pin important notes
- [ ] Set up reminders
- [ ] Explore settings

### Week 3: Advanced
- [ ] Create note references `[[Title]]`
- [ ] Try AI assistant
- [ ] Export notes for backup

---

## 💡 Quick Tips

### Writing Efficiently
- Use voice input for quick capture
- Create note templates for common formats
- Use consistent tag system
- Pin frequently accessed notes

### Staying Organized
- Review notes weekly
- Archive completed tasks
- Use descriptive titles
- Add relevant tags

### Data Safety
- Export notes regularly (Settings → Import/Export)
- Keep backups of important notes
- Optionally configure WebDAV backup, and enable attachment backup if you want images to travel with the archive (only attachments with a usable local copy that are successfully packed can be restored offline)

---

## 🆘 Having Issues?

### Common Issues

**Can't save notes?**
- Check storage space on device
- Try restarting the app
- Check permissions

**Voice input not working?**
- Grant microphone permission
- Check device microphone
- Try in quiet environment

**Import from Memos not working?**
- Check internet connection and that the server address is reachable
- Make sure the access token is valid and not expired
- If the note list is larger than your read limit, raise the limit and retry — nothing is written until the whole list fits
- Attachments larger than the per-file limit are skipped and the affected note is retried on the next import

**Images not loading?**
- Check storage space
- Grant photo permissions
- Restart app

### Get Help
- 📖 Read [FAQ](https://inkpaper.cn/pages/faq.html)
- 🔧 Check [Troubleshooting](#-having-issues)
- 📧 Email: rsbgbn@126.com
- 💬 GitHub: [Discussions](https://github.com/liudengxing/InkPaper/discussions)

---

## 📖 Learn More

Ready to dive deeper? Check out:

- [Markdown Guide](#-creating-your-first-note) - Master Markdown syntax
- [Todo Lists](#-essential-features) - Advanced task management
- [AI Assistant](../../README.md) - Smart writing help

---

<div align="center">

**You're all set!** 🎉

Start writing amazing notes with InkPaper.

[View All Features](README.md) | [FAQ](https://inkpaper.cn/pages/faq.html) | [Get Support](https://github.com/liudengxing/InkPaper/issues)

</div>

