// Full-size pictures, in Basecamp's storage_module.
//
// A picture that fits one network message is embedded as it is. A bigger one is embedded as a
// preview that names its encrypted original (bc04/host/src/original.rs), and the original goes to
// storage_module, the Logos storage node every Basecamp app shares. Whoever opens the document
// sees the preview at once; `request_original` fetches the rest and keeps a screen-size
// rendering under <state>/pictures/<storage id>.
//
// storage_module's calls only dispatch: results are events, matched here by session or id. Its
// events reach every app, so ones nobody here waits for are normal.

#include "nool_backend.h"

#include "logos_sdk.h"
#include "nool_host.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMetaObject>
#include <QPointer>
#include <QTimer>
#include <QUrl>
#include <QUuid>

#include <algorithm>
#include <memory>
#include <utility>

namespace {

// The hub's frame cap (120 KiB), with room for the framing.
constexpr qint64 kInlineMax = 120 * 1024 - 256;
constexpr qint64 kOriginalMax = 100ll * 1024 * 1024;
constexpr qint64 kCacheMax = 500ll * 1024 * 1024;
constexpr qlonglong kBlock = 65536;
constexpr int kFetchesAtOnce = 2;
constexpr int kEarlyMax = 32;

QVariantMap failed(const QString& code, const QString& detail)
{
    return {{QStringLiteral("failure"),
             QVariantMap{{QStringLiteral("code"), code}, {QStringLiteral("detail"), detail}}}};
}

bool isFailure(const QVariantMap& r)
{
    return r.contains(QStringLiteral("failure"));
}

QString errorOf(const LogosResult& r)
{
    const QString e = r.getError();
    return e.isEmpty() ? QStringLiteral("storage did not answer") : e;
}

QString errorOf(const QVariantMap& ev)
{
    const QString e = ev.value(QStringLiteral("error")).toString();
    return e.isEmpty() ? QStringLiteral("failed") : e;
}

bool succeeded(const QVariantMap& ev)
{
    return ev.value(QStringLiteral("success")).toBool();
}

QString dataUrl(const QByteArray& bytes)
{
    const bool png = bytes.startsWith("\x89PNG");
    return QLatin1String(png ? "data:image/png;base64," : "data:image/jpeg;base64,")
        + QString::fromLatin1(bytes.toBase64());
}

QByteArray readAll(const QString& path)
{
    QFile f(path);
    return f.open(QIODevice::ReadOnly) ? f.readAll() : QByteArray();
}

}  // namespace

// Clears what a crash left half done, trims the cache, and brings the storage node up when this
// Nool has pictures in it, so peers can fetch them.
void NoolBackend::openPictures(const QString& stateDir)
{
    work_.setMaxThreadCount(2);
    pictureDir_ = stateDir + QStringLiteral("/pictures");
    QDir(pictureDir_ + QStringLiteral("/tmp")).removeRecursively();
    QDir().mkpath(pictureDir_ + QStringLiteral("/tmp"));
    qint64 kept = 0;
    const auto files = QDir(pictureDir_).entryInfoList(QDir::Files, QDir::Time);  // newest first
    for (const QFileInfo& f : files) {
        kept += f.size();
        if (kept > kCacheMax) QFile::remove(f.absoluteFilePath());
    }
    if (files.isEmpty()) return;
    withStorage([this](const QString& e) {
        if (!e.isEmpty()) log(QStringLiteral("pictures: storage is not up: %1").arg(e));
    });
}

// -- inserting ------------------------------------------------------------------------------------

QVariant NoolBackend::upload_image(QVariantMap args)
{
    return uploadImage(0, args);
}

QVariant NoolBackend::uploadImage(int side, const QVariantMap& args)
{
    const QString object = args.value(QStringLiteral("object")).toString();
    const QUrl url(args.value(QStringLiteral("url")).toString());
    const QString path = url.isLocalFile() ? url.toLocalFile() : args.value(QStringLiteral("url")).toString();
    const QFileInfo info(path);
    if (!info.isFile() || !info.isReadable())
        return failed(QStringLiteral("not-found"), QStringLiteral("the file cannot be read"));
    if (info.size() > kOriginalMax)
        return failed(QStringLiteral("too-large"), QStringLiteral("pictures are limited to 100 MB"));

    static const QStringList pictures{QStringLiteral("png"), QStringLiteral("jpg"), QStringLiteral("jpeg")};
    const bool picture = pictures.contains(info.suffix().toLower());
    if (!picture && info.size() > kInlineMax)
        return failed(QStringLiteral("too-large"), QStringLiteral("files other than pictures are limited to 120 KB"));

    // The session holds the place in the document while the original is stored.
    const QVariantMap init = forward(side, "upload_init", {{QStringLiteral("filename"), info.fileName()},
                                                     {QStringLiteral("object"), object}}).toMap();
    if (isFailure(init)) return init;
    const QString session = init.value(QStringLiteral("session")).toString();

    if (!picture) {
        const QVariantMap r = insertPicture(side, session, readAll(path));
        if (!isFailure(r)) finishUpload(side, object, r);
        return r;
    }
    readyPicture(path, [this, side, object, session](const QByteArray& bytes, const QString& error) {
        if (error.isEmpty()) return finishUpload(side, object, insertPicture(side, session, bytes));
        call(side, "upload_cancel", {{QStringLiteral("session"), session}});
        finishUpload(side, object, failed(QStringLiteral("failed"), error));
    });
    return QVariantMap{};
}

// The PNG or JPEG at `path` as it goes on a page: without what is said in it about its making, and
// a large one as a preview, once the original is in storage. Answers it, or why there is none.
void NoolBackend::readyPicture(const QString& path, std::function<void(QByteArray, QString)> then)
{
    const qint64 size = QFileInfo(path).size();
    if (size > kOriginalMax) return then({}, QStringLiteral("pictures are limited to 100 MB"));
    if (size <= kInlineMax) {
        const QByteArray raw = readAll(path);
        uint8_t* out = nullptr;
        size_t len = 0;
        char err[512] = {0};
        if (nool_picture_clean(reinterpret_cast<const uint8_t*>(raw.constData()), size_t(raw.size()), &out, &len,
                               err, sizeof err) != 0)
            return then({}, QString::fromUtf8(err));
        const QByteArray cleaned(reinterpret_cast<const char*>(out), qsizetype(len));
        nool_host_free(out, len);
        return then(cleaned, {});
    }

    const QString sealed = pictureDir_ + QStringLiteral("/tmp/") + QUuid::createUuid().toString(QUuid::WithoutBraces);
    const QString screen = sealed + QStringLiteral("-screen");
    auto drop = [this, sealed, screen, then](const QString& why) {
        QFile::remove(sealed);
        QFile::remove(screen);
        log(QStringLiteral("pictures: not inserted: %1").arg(why));
        then({}, why);
    };
    work_.start([this, path, sealed, screen, drop, then] {
        char err[512] = {0};
        std::shared_ptr<NoolOriginal> original(
            nool_original_prepare(path.toUtf8().constData(), sealed.toUtf8().constData(),
                                  screen.toUtf8().constData(), err, sizeof err),
            &nool_original_free);
        const QString why = QString::fromUtf8(err);
        QMetaObject::invokeMethod(this, [this, sealed, screen, drop, then, original, why] {
            if (stopping_) return;
            if (!original) return drop(why);
            storeFile(sealed, [this, sealed, screen, drop, then, original](const QString& cid, const QString& e) {
                if (cid.isEmpty())
                    return drop(QStringLiteral("the picture could not be put in storage (%1)").arg(e));
                uint8_t* out = nullptr;
                size_t len = 0;
                char err2[512] = {0};
                if (nool_original_embed(original.get(), cid.toUtf8().constData(), &out, &len, err2, sizeof err2) != 0)
                    return drop(QString::fromUtf8(err2));
                const QByteArray embed(reinterpret_cast<const char*>(out), qsizetype(len));
                nool_host_free(out, len);
                QFile::remove(sealed);
                QFile::rename(screen, screenPath(cid));
                log(QStringLiteral("pictures: stored %1 (%2 byte preview)").arg(cid).arg(embed.size()));
                then(embed, {});
            });
        }, Qt::QueuedConnection);
    });
}

// An agent's picture (agents_picture_event): the hub waits for how it went.
void NoolBackend::agentPicture(const QVariantMap& ev)
{
    readyPicture(ev.value(QStringLiteral("path")).toString(), [this, id = ev.value(QStringLiteral("id"))](const QByteArray& bytes, const QString& error) {
        QVariantMap made{{QStringLiteral("id"), id}};
        if (error.isEmpty()) made.insert(QStringLiteral("data"), bytes);
        else made.insert(QStringLiteral("failure"), error);
        forward(0, "agents_picture", made);
    });
}

QVariantMap NoolBackend::insertPicture(int side, const QString& session, const QByteArray& bytes)
{
    constexpr qsizetype kChunk = 1024 * 1024;
    for (qsizetype off = 0; off < bytes.size(); off += kChunk) {
        const QVariantMap r = forward(side, "upload_chunk", {{QStringLiteral("session"), session},
                                                       {QStringLiteral("data"), bytes.mid(off, kChunk)}}).toMap();
        if (isFailure(r)) return r;
    }
    return forward(side, "upload_finalize", {{QStringLiteral("session"), session}}).toMap();
}

void NoolBackend::finishUpload(int side, const QString& object, const QVariantMap& result)
{
    QVariantMap ev{{QStringLiteral("object"), object}};
    if (isFailure(result)) ev.insert(QStringLiteral("failure"), result.value(QStringLiteral("failure")));
    else ev.insert(QStringLiteral("last"), result.value(QStringLiteral("last")));
    if (side > 0) sayBeside(QStringLiteral("upload_finished"), ev);
    else Q_EMIT uploadFinished(ev);
}

// -- showing --------------------------------------------------------------------------------------

QVariant NoolBackend::request_original(QVariantMap args)
{
    return original(0, args);
}

QVariant NoolBackend::original(int side, const QVariantMap& args)
{
    const QVariantMap none{{QStringLiteral("state"), QStringLiteral("none")}};
    const QString artifact = args.value(QStringLiteral("artifact")).toString();
    const QVariantMap r = forward(side, "request_image", {{QStringLiteral("artifact"), artifact}}).toMap();
    const QString url = r.value(QStringLiteral("data_url")).toString();
    const QLatin1String jpeg("data:image/jpeg;base64,");
    if (!url.startsWith(jpeg)) return none;
    const QByteArray embed = QByteArray::fromBase64(QStringView(url).mid(jpeg.size()).toLatin1());
    char cidBuf[160] = {0};
    uint64_t sealedSize = 0;
    if (!nool_original_find(reinterpret_cast<const uint8_t*>(embed.constData()), size_t(embed.size()),
                            cidBuf, sizeof cidBuf, &sealedSize))
        return none;
    const QString cid = QString::fromLatin1(cidBuf);

    QFile cached(screenPath(cid));
    if (cached.open(QIODevice::ReadOnly)) {
        cached.setFileTime(QDateTime::currentDateTime(), QFileDevice::FileModificationTime);  // recently used
        return QVariantMap{{QStringLiteral("state"), QStringLiteral("ready")},
                           {QStringLiteral("data_url"), dataUrl(cached.readAll())}};
    }
    auto it = std::find_if(fetches_.begin(), fetches_.end(), [&](const Fetch& f) { return f.cid == cid; });
    if (it == fetches_.end()) {
        fetches_.push_back({cid, qint64(sealedSize), embed, {artifact}});
        nextFetch();
    } else if (!it->artifacts.contains(artifact)) {
        it->artifacts.append(artifact);
    }
    return QVariantMap{{QStringLiteral("state"), QStringLiteral("fetching")}};
}

void NoolBackend::nextFetch()
{
    if (fetching_ >= kFetchesAtOnce || fetching_ >= int(fetches_.size())) return;
    runFetch(fetches_[size_t(fetching_++)]);
}

// Look the original up (it answers "nobody has it" without holding the node up), check it is the
// size the preview says, then fetch, decrypt and render it.
void NoolBackend::runFetch(Fetch f)
{
    withStorage([this, f](const QString& e) {
        if (!e.isEmpty()) return endFetch(f, e);
        awaitStorage(QStringLiteral("manifest:") + f.cid, 90'000, [this, f](const Event& ev) {
            if (!succeeded(ev)) return endFetch(f, errorOf(ev));
            const qint64 size = ev.value(QStringLiteral("manifest")).toMap().value(QStringLiteral("datasetSize")).toLongLong();
            if (size != f.sealedSize)
                return endFetch(f, QStringLiteral("stored as %1 bytes, not %2").arg(size).arg(f.sealedSize));
            const QString sealed = pictureDir_ + QStringLiteral("/tmp/") + f.cid;
            awaitStorage(QStringLiteral("download:") + f.cid, 600'000, [this, f, sealed](const Event& ev) {
                if (!succeeded(ev)) {
                    QFile::remove(sealed);
                    return endFetch(f, errorOf(ev));
                }
                const QString screen = screenPath(f.cid);
                work_.start([this, f, sealed, screen] {
                    char err[512] = {0};
                    nool_original_open(reinterpret_cast<const uint8_t*>(f.embed.constData()), size_t(f.embed.size()),
                                       sealed.toUtf8().constData(), screen.toUtf8().constData(), err, sizeof err);
                    QFile::remove(sealed);
                    const QString why = QString::fromUtf8(err);
                    QMetaObject::invokeMethod(this, [this, f, why] { endFetch(f, why); }, Qt::QueuedConnection);
                });
            });
            QPointer<NoolBackend> self(this);
            // Kept and served on: every reader becomes another place to fetch it from.
            modules().storage_module.downloadToUrlAsync(f.cid, sealed, false, kBlock, false, true, [self, f](LogosResult r) {
                if (r.success || !self) return;
                const QString e = errorOf(r);
                QMetaObject::invokeMethod(self, [self, f, e] {
                    if (self) self->storageEvent(QStringLiteral("download"), QStringLiteral("cid"),
                        QString::fromUtf8(QJsonDocument(QJsonObject{{"cid", f.cid}, {"success", false}, {"error", e}}).toJson()));
                }, Qt::QueuedConnection);
            });
        });
        modules().storage_module.downloadManifestAsync(f.cid, false, true, [](LogosResult) {});
    });
}

void NoolBackend::endFetch(const Fetch& f, const QString& error)
{
    if (stopping_) return;
    auto it = std::find_if(fetches_.begin(), fetches_.end(), [&](const Fetch& g) { return g.cid == f.cid; });
    if (it == fetches_.end()) return;
    const QStringList artifacts = it->artifacts;
    fetches_.erase(it);
    --fetching_;
    const QByteArray bytes = error.isEmpty() ? readAll(screenPath(f.cid)) : QByteArray();
    log(error.isEmpty() ? QStringLiteral("pictures: fetched %1").arg(f.cid)
                        : QStringLiteral("pictures: %1 is not available: %2").arg(f.cid, error));
    for (const QString& a : artifacts) {
        QVariantMap ev{{QStringLiteral("artifact"), a}};
        if (bytes.isEmpty()) {
            Q_EMIT originalMissing(ev);
            sayBeside(QStringLiteral("original_missing"), ev);
        } else {
            ev.insert(QStringLiteral("data_url"), dataUrl(bytes));
            Q_EMIT originalReady(ev);
            sayBeside(QStringLiteral("original_ready"), ev);
        }
    }
    nextFetch();
}

// -- storage_module -------------------------------------------------------------------------------

// Puts a file in storage and answers its id.
void NoolBackend::storeFile(const QString& path, std::function<void(QString, QString)> then)
{
    withStorage([this, path, then](const QString& e) {
        if (!e.isEmpty()) return then({}, e);
        QPointer<NoolBackend> self(this);
        ++storing_;
        modules().storage_module.uploadUrlAsync(path, kBlock, true, [self, then](LogosResult r) {
            if (!self) return;
            const QString session = r.success ? r.getString() : QString();
            const QString e = r.success ? QString() : errorOf(r);
            QMetaObject::invokeMethod(self, [self, then, session, e] {
                if (!self) return;
                // Results that beat their session id here were kept; others' are dropped.
                const auto early = self->earlyUploads_;
                if (--self->storing_ == 0) self->earlyUploads_.clear();
                if (session.isEmpty()) return then({}, e);
                auto done = [then](const Event& ev) {
                    if (succeeded(ev)) then(ev.value(QStringLiteral("cid")).toString(), {});
                    else then({}, errorOf(ev));
                };
                const QString key = QStringLiteral("upload:") + session;
                if (early.contains(key)) return done(early.value(key));
                self->awaitStorage(key, 180'000, done);
            }, Qt::QueuedConnection);
        });
    });
}

// Runs `then` once the storage node runs ("" or why it does not). The node is one per Basecamp:
// the package downloader may have made it, or be making it, so a refused init or start only
// counts when the node never comes up.
void NoolBackend::withStorage(std::function<void(QString)> then)
{
    armStorageEvents();
    storageWaiters_.push_back(std::move(then));
    if (storageWaiters_.size() > 1) return;
    QPointer<NoolBackend> self(this);
    auto onMain = [self](std::function<void(NoolBackend*)> f) {
        if (self) QMetaObject::invokeMethod(self, [self, f] { if (self && !self->stopping_) f(self); }, Qt::QueuedConnection);
    };
    modules().storage_module.isRunningAsync([onMain](bool running) {
        onMain([onMain, running](NoolBackend* b) {
            if (running) return b->storageUp({});
            b->modules().storage_module.loadConfigOrDefaultAsync([onMain](LogosResult r) {
                const QString config = r.success ? r.getString() : QString();
                const QString e = r.success ? QString() : errorOf(r);
                onMain([onMain, config, e](NoolBackend* b) {
                    if (config.isEmpty()) return b->storageUp(e.isEmpty() ? QStringLiteral("no storage settings") : e);
                    b->log(QStringLiteral("pictures: starting the storage node"));
                    b->modules().storage_module.initAsync(config, [onMain](bool) {
                        onMain([onMain](NoolBackend* b) {
                            b->modules().storage_module.startAsync([onMain](bool) {
                                onMain([](NoolBackend* b) { b->pollStorage(60); });
                            });
                        });
                    });
                });
            });
        });
    });
}

void NoolBackend::pollStorage(int triesLeft)
{
    QPointer<NoolBackend> self(this);
    modules().storage_module.isRunningAsync([self, triesLeft](bool running) {
        if (!self) return;
        QMetaObject::invokeMethod(self, [self, triesLeft, running] {
            if (!self || self->stopping_) return;
            if (running) return self->storageUp({});
            if (triesLeft <= 0) return self->storageUp(QStringLiteral("the storage node did not start"));
            QTimer::singleShot(500, self, [self, triesLeft] { if (self) self->pollStorage(triesLeft - 1); });
        }, Qt::QueuedConnection);
    });
}

void NoolBackend::storageUp(const QString& error)
{
    auto waiting = std::move(storageWaiters_);
    storageWaiters_.clear();
    for (auto& then : waiting) then(error);
}

void NoolBackend::armStorageEvents()
{
    if (storageEventsArmed_) return;
    storageEventsArmed_ = true;
    QPointer<NoolBackend> self(this);
    auto on = [self](const char* kind, const char* keyField) {
        return [self, kind = QString::fromLatin1(kind), keyField = QString::fromLatin1(keyField)](const QString& payload) {
            if (!self) return;
            QMetaObject::invokeMethod(self, [self, kind, keyField, payload] {
                if (self && !self->stopping_) self->storageEvent(kind, keyField, payload);
            }, Qt::QueuedConnection);
        };
    };
    auto& s = modules().storage_module;
    s.onStorageUploadDone(on("upload", "sessionId"));
    s.onStorageDownloadManifestDone(on("manifest", "cid"));
    s.onStorageDownloadDone(on("download", "sessionId"));  // a download's session is its id
}

void NoolBackend::storageEvent(const QString& kind, const QString& keyField, const QString& payload)
{
    const Event ev = QJsonDocument::fromJson(payload.toUtf8()).object().toVariantMap();
    const QString key = kind + QLatin1Char(':') + ev.value(keyField).toString();
    auto it = storageWaits_.find(key);
    if (it != storageWaits_.end()) {
        auto then = std::move(it->second);
        storageWaits_.erase(it);
        then(ev);
    } else if (kind == QLatin1String("upload") && storing_ > 0 && earlyUploads_.size() < kEarlyMax) {
        earlyUploads_.insert(key, ev);
    }
}

void NoolBackend::awaitStorage(const QString& key, int timeoutMs, std::function<void(Event)> then)
{
    const quint64 id = nextWait_++;
    storageWaits_.insert(key, {id, std::move(then)});
    QTimer::singleShot(timeoutMs, this, [this, key, id] {
        auto it = storageWaits_.find(key);
        if (it == storageWaits_.end() || it->first != id) return;
        auto then = std::move(it->second);
        storageWaits_.erase(it);
        then({{QStringLiteral("success"), false}, {QStringLiteral("error"), QStringLiteral("timed out")}});
    });
}
