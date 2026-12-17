import Combine
import Foundation

/// Queries and mutations over HTTP POST.
public final class GraphQLHTTPClient {
    private let endpoint: URL
    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder = JSONEncoder()

    public init(endpoint: URL, session: URLSession = .shared, decoder: JSONDecoder = .graphQL) {
        self.endpoint = endpoint
        self.session = session
        self.decoder = decoder
    }

    public func execute<ResponseData: Decodable>(
        _ operation: GraphQLOperation<ResponseData>
    ) -> AnyPublisher<ResponseData, GraphQLClientError> {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        do {
            request.httpBody = try encoder.encode(operation.payload)
        } catch {
            return Fail(error: .wrap(error)).eraseToAnyPublisher()
        }

        let decoder = self.decoder
        return session.dataTaskPublisher(for: request)
            .tryMap { data, response -> ResponseData in
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    throw GraphQLClientError.httpStatus(http.statusCode)
                }
                return try decoder.decode(GraphQLResponse<ResponseData>.self, from: data).unwrap()
            }
            .mapError(GraphQLClientError.wrap)
            .eraseToAnyPublisher()
    }
}
