#if os(iOS)
//
//  XixAixPreviewViewController.swift
//  Xix：源页 Aix 入口。未激活也能浏览全部应用，点下载才要卡密。
//

import UIKit

private struct XixAixPreviewResponse: Decodable
{
    struct App: Decodable
    {
        struct Version: Decodable { let version: String?; let size: Int64? }
        let name: String
        let bundleIdentifier: String?
        let subtitle: String?
        let localizedDescription: String?
        let iconURL: URL?
        let versions: [Version]?
    }
    let apps: [App]
}

final class XixAixPreviewViewController: UITableViewController, UISearchResultsUpdating
{
    private var apps: [XixAixPreviewResponse.App] = []
    private var filtered: [XixAixPreviewResponse.App] = []
    private let searchController = UISearchController(searchResultsController: nil)

    override func viewDidLoad()
    {
        super.viewDidLoad()
        title = "Aix 软件源"
        view.backgroundColor = ShellTheme.background
        tableView.backgroundColor = ShellTheme.background
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "Cell")
        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = "搜索应用"
        navigationItem.searchController = searchController
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: XixAixSourceStore.isActivated ? "已激活" : "激活",
            style: .plain, target: self, action: #selector(openActivation))
        loadPreview()
    }

    override func viewWillAppear(_ animated: Bool)
    {
        super.viewWillAppear(animated)
        navigationItem.rightBarButtonItem?.title = XixAixSourceStore.isActivated ? "已激活" : "激活"
    }

    @objc private func openActivation()
    {
        navigationController?.pushViewController(XixAixSourceViewController(), animated: true)
    }

    private func loadPreview()
    {
        Task { @MainActor in
            do
            {
                let url = URL(string: "https://aix00026.github.io/Aix/preview.json")!
                var request = URLRequest(url: url)
                request.cachePolicy = .reloadIgnoringLocalCacheData
                let (data, _) = try await URLSession.shared.data(for: request)
                let response = try JSONDecoder().decode(XixAixPreviewResponse.self, from: data)
                apps = response.apps
                filtered = apps
                title = "Aix 软件源（\(apps.count)）"
                tableView.reloadData()
            }
            catch
            {
                let alert = UIAlertController(title: "Aix 源加载失败",
                                              message: "请检查网络后重试。",
                                              preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "知道了", style: .default))
                present(alert, animated: true)
            }
        }
    }

    func updateSearchResults(for searchController: UISearchController)
    {
        let query = (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespaces)
        filtered = query.isEmpty ? apps : apps.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || ($0.subtitle ?? "").localizedCaseInsensitiveContains(query)
                || ($0.bundleIdentifier ?? "").localizedCaseInsensitiveContains(query)
        }
        tableView.reloadData()
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int
    {
        filtered.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell
    {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
        let app = filtered[indexPath.row]
        var content = cell.defaultContentConfiguration()
        content.text = app.name
        let version = app.versions?.first?.version ?? ""
        content.secondaryText = [app.subtitle ?? "", version.isEmpty ? "" : "v\(version)"]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        content.image = UIImage(systemName: "app.fill")
        content.imageProperties.tintColor = ShellTheme.accentColor
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        if let iconURL = app.iconURL
        {
            Task { @MainActor in
                guard let (data, _) = try? await URLSession.shared.data(from: iconURL),
                      let image = UIImage(data: data),
                      tableView.indexPath(for: cell) == indexPath else { return }
                var updated = cell.defaultContentConfiguration()
                updated.text = content.text
                updated.secondaryText = content.secondaryText
                updated.image = image
                updated.imageProperties.maximumSize = CGSize(width: 44, height: 44)
                updated.imageProperties.cornerRadius = 10
                cell.contentConfiguration = updated
            }
        }
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath)
    {
        tableView.deselectRow(at: indexPath, animated: true)
        let app = filtered[indexPath.row]
        let activated = XixAixSourceStore.isActivated
        let alert = UIAlertController(
            title: app.name,
            message: app.localizedDescription ?? app.subtitle ?? "",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "关闭", style: .cancel))
        alert.addAction(UIAlertAction(title: activated ? "去源页下载" : "下载（需卡密激活）",
                                      style: .default) { [weak self] _ in
            if activated
            {
                self?.navigationController?.popViewController(animated: true)
            }
            else
            {
                self?.openActivation()
            }
        })
        present(alert, animated: true)
    }
}
#endif
