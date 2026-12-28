#pragma once

// Nool's backend on Basecamp 0.4.x: the core module nool_backend that the view reaches as
// logos.module("nool").
//
// It holds no Nool logic. Nool's modules (the nool_module hub and the nool_backend
// session, built for logos-core-nim) ship beside this plugin and run inside nool-host
// (bc04/host), which plays logosd for them; this class only translates:
//   - each .rep SLOT -> the backend method of the same name (QVariantMap <-> CBOR);
//   - the backend's events -> the view-state PROPs, the event SIGNALs and the pages model;
//   - the hub's delivery_module v1 calls -> Basecamp 0.4.x's delivery_module, and its events back.
// It also keeps full-size pictures in storage_module (nool_pictures.cpp).

#include "logos_module_context.h"
#include "rep_nool_source.h"

#include <QAbstractListModel>
#include <QByteArray>
#include <QHash>
#include <QStringList>
#include <QThreadPool>
#include <QVariantList>

#include <atomic>
#include <functional>
#include <vector>

struct NoolHost;

namespace nool {

// The page list: rows of `page_row` maps, kept by `pages_delta_event`.
class PagesModel final : public QAbstractListModel {
    Q_OBJECT
public:
    PagesModel(QStringList roles, QObject* parent = nullptr);
    int rowCount(const QModelIndex& parent = {}) const override;
    QVariant data(const QModelIndex& index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    void reset(const QVariantList& rows);
    void pushData(int first, int count);
    const QVariantList& rows() const { return rows_; }
    void apply(const QVariantList& ops);

private:
    QStringList roles_;
    QVariantList rows_;
};

}  // namespace nool

class NoolBackend : public NoolSimpleSource, public LogosModuleContext {
    Q_OBJECT
    // The page list is not a remoted model: Basecamp 0.4.x's QtRO model replica crashes on
    // quick structural changes (rowsRemoved against a stale cache). The view reads pageRows.

public:
    explicit NoolBackend(QObject* parent = nullptr);
    ~NoolBackend() override;

    QAbstractItemModel* pages() const;

#include "nool_glue.inc"

    // nool-host's callbacks land here (on any thread).
    void postEvent(int side, QString id, QByteArray cbor);
    int delivery(const QString& op, const QString& topic, const QByteArray& payload, QString& err);
    void log(const QString& line) const;

protected:
    void onContextReady() override;
    LogosShutdown aboutToUnload() override;

private:
    // `side`: which half of the window, 0 or 1. The second has a session of its own in the host.
    QVariant forward(int side, const char* method, const QVariantMap& args);
    QVariant call(int side, const char* method, const QVariantMap& args, QString* err = nullptr);
    void handleEvent(int side, const QString& id, const QByteArray& cbor);
    void sayBeside(const QString& name, const QVariantMap& payload);
    QVariantMap viewState(int side);
    void setStateField(const QString& field, const QVariant& value);
    bool emitEvent(const QString& id, const QVariantMap& payload);
    void hydrate();
    static const QStringList& pageRoles();

    // delivery_module, on the main thread.
    void deliveryOnMain(const QString& op, const QString& topic, const QByteArray& payload,
                        std::function<void(int, QString)> done);
    void armDeliveryEvents();
    void sendPaced(const QString& topic, const QByteArray& payload, std::function<void(int, QString)> done,
                   int delayMs, int waitedMs);
    void finishStarts(bool ok, const QString& message);
    std::vector<std::function<void(int, QString)>> pendingStarts_;

    // Full-size pictures in storage_module (nool_pictures.cpp). Main thread only, but for the
    // image work, which runs on `work_`.
    struct Fetch {
        QString cid;
        qint64 sealedSize = 0;
        QByteArray embed;
        QStringList artifacts;  // who asked
    };
    using Event = QVariantMap;
    void openPictures(const QString& stateDir);
    void readyPicture(const QString& path, std::function<void(QByteArray bytes, QString error)> then);
    void agentPicture(const QVariantMap& ev);
    QVariant uploadImage(int side, const QVariantMap& args);
    QVariant original(int side, const QVariantMap& args);
    QVariantMap insertPicture(int side, const QString& session, const QByteArray& bytes);
    void finishUpload(int side, const QString& object, const QVariantMap& result);
    void withStorage(std::function<void(QString)> then);
    void pollStorage(int triesLeft);
    void storageUp(const QString& error);
    void armStorageEvents();
    void storageEvent(const QString& kind, const QString& keyField, const QString& payload);
    void awaitStorage(const QString& key, int timeoutMs, std::function<void(Event)> then);
    void storeFile(const QString& path, std::function<void(QString cid, QString error)> then);
    void nextFetch();
    void runFetch(Fetch f);
    void endFetch(const Fetch& f, const QString& error);
    QString screenPath(const QString& cid) const { return pictureDir_ + QLatin1Char('/') + cid; }

    QString pictureDir_;
    QThreadPool work_;
    std::vector<std::function<void(QString)>> storageWaiters_;
    bool storageEventsArmed_ = false;
    quint64 nextWait_ = 1;
    QHash<QString, std::pair<quint64, std::function<void(Event)>>> storageWaits_;
    int storing_ = 0;                     // uploads whose session id is not back yet
    QHash<QString, Event> earlyUploads_;  // finished while `storing_`
    std::vector<Fetch> fetches_;          // the first `fetching_` are running
    int fetching_ = 0;

    nool::PagesModel* pages_;
    nool::PagesModel* besidePages_;
    bool beside_ = false;  // there has been a second half
    std::atomic<NoolHost*> host_{nullptr};
    std::atomic<bool> stopping_{false};
    bool deliveryEventsArmed_ = false;
};
