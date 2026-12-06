@Entry
@Component
struct Game {
  build() {
    Stack() {
      XComponent({ id: 'SDL_XComponent', type: XComponentType.SURFACE, libraryname: 'SDL3' })
        .width('100%')
        .height('100%')
    }.width('100%').height('100%')
  }
}
